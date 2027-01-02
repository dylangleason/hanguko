defmodule Hanguko.Content.Importer.Applier do
  @moduledoc """
  Applies an import plan within a database transaction.

  Content rows are saved first; the dialogue and reading dependency junction
  rows are then synced to exactly what the packs declare — inserted where
  missing, removed where no longer declared — and the junction rows of
  dialogues and readings that left the packs are removed with them. Junction
  rows carry no user data, so unlike content rows they are synced rather than
  merely added to. The queries over them live in `Hanguko.Content.Queries`,
  like every other curriculum query.
  """
  alias Ecto.Changeset
  alias Hanguko.Repo

  alias Hanguko.Content.{
    DialogueGrammarDependency,
    DialogueItemDependency,
    ReadingGrammarDependency,
    ReadingItemDependency
  }

  alias Hanguko.Content.Queries
  alias Hanguko.Content.Importer.Pack

  @empty_stats %{created: 0, updated: 0, unchanged: 0, retired: 0}

  # The comprehension material kinds the packs carry, as the plan and the id
  # index name them.
  @material_kinds [reading: :readings, dialogue: :dialogues]

  # The dependency kinds each material declares, as the material's
  # `dependencies` names them and the index table the declared keys resolve
  # against.
  @dependency_kinds [items: :items, grammar_points: :grammar_points]

  # Each kind's dependency junctions: the material's own id column in them,
  # and per dependency kind the junction schema, the column the dependency
  # target lives in, and the queries over the junction rows. Syncing the
  # rows is one shape - remove what is no longer declared, insert what is
  # missing - so the shape lives once, in `sync_dependencies!/4`, instead of
  # once per kind per dependency.
  @dependencies %{
    reading: %{
      material_field: :reading_id,
      items:
        {ReadingItemDependency, :item_id, &Queries.reading_item_dependency_ids/1,
         &Queries.stale_reading_item_dependencies/2},
      grammar_points:
        {ReadingGrammarDependency, :grammar_point_id, &Queries.reading_grammar_dependency_ids/1,
         &Queries.stale_reading_grammar_dependencies/2}
    },
    dialogue: %{
      material_field: :dialogue_id,
      items:
        {DialogueItemDependency, :item_id, &Queries.dialogue_item_dependency_ids/1,
         &Queries.stale_dialogue_item_dependencies/2},
      grammar_points:
        {DialogueGrammarDependency, :grammar_point_id, &Queries.dialogue_grammar_dependency_ids/1,
         &Queries.stale_dialogue_grammar_dependencies/2}
    }
  }

  @doc """
  Applies the planned changesets inside a single transaction, syncs the
  dialogues' and readings' dependency junction rows, and marks missing rows as
  retired.

  Returns `{:ok, %{decks: stats, items: stats, grammar_points: stats, readings: stats, dialogues: stats}}`.
  """
  def apply_plan(planned) do
    Repo.transact(fn ->
      {stats, index} = apply_content(planned)
      retired = retire_missing(planned)
      apply_comprehension_dependencies(planned, index)

      {:ok,
       stats
       |> put_in([:decks, :retired], retired.decks)
       |> put_in([:items, :retired], retired.items)
       |> put_in([:grammar_points, :retired], retired.points)
       |> put_in([:readings, :retired], retired.readings)
       |> put_in([:dialogues, :retired], retired.dialogues)}
    end)
  end

  # Saves every planned content row, in dependency order: decks, then items
  # and grammar points, then readings and dialogues. Returns the per-table
  # stats and an index of the saved rows' ids, keyed the way packs name them:
  # items by source key, grammar points, readings and dialogues by slug.
  defp apply_content(planned) do
    empty = %{
      decks: @empty_stats,
      items: @empty_stats,
      grammar_points: @empty_stats,
      readings: @empty_stats,
      dialogues: @empty_stats
    }

    index = %{items: %{}, grammar_points: %{}, readings: %{}, dialogues: %{}}

    Enum.reduce(planned, {empty, index}, fn pack, {stats, index} ->
      {deck_result, deck} = save(pack.deck)
      stats = bump(stats, :decks, deck_result)

      {stats, index} =
        Enum.reduce(pack.items, {stats, index}, fn {_label, cs}, {stats, index} ->
          {result, item} =
            cs
            |> Changeset.put_change(:deck_id, deck.id)
            # An item outside a `grammar:` block belongs to no point,
            # even if it was one of its examples before.
            |> Changeset.put_change(:grammar_point_id, nil)
            |> save()

          {bump(stats, :items, result), put(index, :items, item.source_key, item.id)}
        end)

      {stats, index} =
        Enum.reduce(pack.grammar, {stats, index}, fn point, {stats, index} ->
          {point_result, saved} = save(Changeset.put_change(point.point, :deck_id, deck.id))
          stats = bump(stats, :grammar_points, point_result)

          {stats, index} =
            Enum.reduce(point.examples, {stats, index}, fn {_label, cs}, {stats, index} ->
              {result, item} =
                cs
                |> Changeset.put_change(:deck_id, deck.id)
                |> Changeset.put_change(:grammar_point_id, saved.id)
                |> save()

              {bump(stats, :items, result), put(index, :items, item.source_key, item.id)}
            end)

          {stats, put(index, :grammar_points, saved.slug, saved.id)}
        end)

      {stats, index} =
        Enum.reduce(pack.readings, {stats, index}, fn reading, {stats, index} ->
          {reading_result, saved} = save(Changeset.put_change(reading.reading, :deck_id, deck.id))

          {bump(stats, :readings, reading_result), put(index, :readings, saved.slug, saved.id)}
        end)

      Enum.reduce(pack.dialogues, {stats, index}, fn dialogue, {stats, index} ->
        {dialogue_result, saved} =
          save(Changeset.put_change(dialogue.dialogue, :deck_id, deck.id))

        {bump(stats, :dialogues, dialogue_result), put(index, :dialogues, saved.slug, saved.id)}
      end)
    end)
  end

  defp retire_missing(planned) do
    slugs = Enum.map(planned, & &1.slug)
    point_slugs = for pack <- planned, point <- pack.grammar, do: point.slug
    reading_slugs = for pack <- planned, reading <- pack.readings, do: reading.slug
    dialogue_slugs = for pack <- planned, dialogue <- pack.dialogues, do: dialogue.slug
    keys = Pack.all_source_keys(planned)

    now = DateTime.utc_now(:second)

    retire = [set: [retired: true, updated_at: now]]
    {decks, _} = Repo.update_all(Queries.missing_decks(slugs), retire)
    {items, _} = Repo.update_all(Queries.missing_items(keys), retire)
    {points, _} = Repo.update_all(Queries.missing_grammar_points(point_slugs), retire)
    {readings, _} = Repo.update_all(Queries.missing_readings(reading_slugs), retire)
    {dialogues, _} = Repo.update_all(Queries.missing_dialogues(dialogue_slugs), retire)

    %{decks: decks, items: items, points: points, readings: readings, dialogues: dialogues}
  end

  # Syncs each material's junction rows to exactly what its pack declares -
  # inserted where missing, removed where no longer declared - then removes
  # the junction rows of material that left the packs: retired material gates
  # nothing, and its dependencies are declared again if it returns. Readings
  # and dialogues are the same shape, so one loop covers both kinds.
  defp apply_comprehension_dependencies(planned, index) do
    for {kind, key} <- @material_kinds, pack <- planned, material <- Map.fetch!(pack, key) do
      material_id = Map.fetch!(index, key)[material.slug]
      deps = Map.fetch!(@dependencies, kind)

      for {dep, index_key} <- @dependency_kinds do
        {junction, target_field, ids_query, stale_query} = Map.fetch!(deps, dep)

        desired_ids =
          for source_key <- Map.fetch!(material.dependencies, dep),
              do: Map.fetch!(index, index_key)[source_key]

        sync_dependencies!(
          {junction, target_field, ids_query, stale_query},
          deps.material_field,
          material_id,
          desired_ids
        )
      end
    end

    Repo.delete_all(Queries.retired_reading_item_dependencies())
    Repo.delete_all(Queries.retired_reading_grammar_dependencies())
    Repo.delete_all(Queries.retired_dialogue_item_dependencies())
    Repo.delete_all(Queries.retired_dialogue_grammar_dependencies())
  end

  # One junction table of one material, synced to exactly `desired_ids`: the
  # rows no longer declared are removed, the rows missing are inserted.
  defp sync_dependencies!(
         {junction, target_field, ids_query, stale_query},
         material_field,
         material_id,
         desired_ids
       ) do
    existing_ids = ids_query.(material_id) |> Repo.all()
    stale_ids = existing_ids -- desired_ids

    if stale_ids != [] do
      Repo.delete_all(stale_query.(material_id, stale_ids))
    end

    for target_id <- desired_ids -- existing_ids do
      Repo.insert!(struct(junction, [{material_field, material_id}, {target_field, target_id}]))
    end
  end

  defp save(%Changeset{data: %{__meta__: %{state: :built}}} = cs),
    do: {:created, Repo.insert!(cs)}

  defp save(%Changeset{changes: changes} = cs) when map_size(changes) == 0,
    do: {:unchanged, cs.data}

  defp save(cs), do: {:updated, Repo.update!(cs)}

  defp bump(stats, table, result), do: update_in(stats, [table, result], &(&1 + 1))

  defp put(index, table, key, value), do: put_in(index, [table, key], value)
end
