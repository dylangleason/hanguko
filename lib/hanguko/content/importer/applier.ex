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

  # Syncs each planned reading's junction rows to its declared dependencies,
  # then each dialogue's, then removes the rows of dialogues and readings that
  # left the packs: retired material gates nothing, and its dependencies are
  # declared again if it returns.
  defp apply_comprehension_dependencies(planned, index) do
    for pack <- planned, reading <- pack.readings do
      reading_id = index.readings[reading.slug]
      item_ids = Enum.map(reading.dependencies.items, &index.items[&1])
      point_ids = Enum.map(reading.dependencies.grammar_points, &index.grammar_points[&1])

      sync_item_dependencies!(reading_id, item_ids)
      sync_grammar_dependencies!(reading_id, point_ids)
    end

    for pack <- planned, dialogue <- pack.dialogues do
      dialogue_id = index.dialogues[dialogue.slug]
      item_ids = Enum.map(dialogue.dependencies.items, &index.items[&1])
      point_ids = Enum.map(dialogue.dependencies.grammar_points, &index.grammar_points[&1])

      sync_dialogue_item_dependencies!(dialogue_id, item_ids)
      sync_dialogue_grammar_dependencies!(dialogue_id, point_ids)
    end

    Repo.delete_all(Queries.retired_reading_item_dependencies())
    Repo.delete_all(Queries.retired_reading_grammar_dependencies())
    Repo.delete_all(Queries.retired_dialogue_item_dependencies())
    Repo.delete_all(Queries.retired_dialogue_grammar_dependencies())
  end

  defp sync_item_dependencies!(reading_id, desired_item_ids) do
    existing_item_ids = Queries.reading_item_dependency_ids(reading_id) |> Repo.all()
    stale_item_ids = existing_item_ids -- desired_item_ids

    if stale_item_ids != [] do
      Repo.delete_all(Queries.stale_reading_item_dependencies(reading_id, stale_item_ids))
    end

    for item_id <- desired_item_ids -- existing_item_ids do
      Repo.insert!(%ReadingItemDependency{reading_id: reading_id, item_id: item_id})
    end
  end

  defp sync_grammar_dependencies!(reading_id, desired_point_ids) do
    existing_point_ids = Queries.reading_grammar_dependency_ids(reading_id) |> Repo.all()
    stale_point_ids = existing_point_ids -- desired_point_ids

    if stale_point_ids != [] do
      Repo.delete_all(Queries.stale_reading_grammar_dependencies(reading_id, stale_point_ids))
    end

    for point_id <- desired_point_ids -- existing_point_ids do
      Repo.insert!(%ReadingGrammarDependency{reading_id: reading_id, grammar_point_id: point_id})
    end
  end

  defp sync_dialogue_item_dependencies!(dialogue_id, desired_item_ids) do
    existing_item_ids = Queries.dialogue_item_dependency_ids(dialogue_id) |> Repo.all()
    stale_item_ids = existing_item_ids -- desired_item_ids

    if stale_item_ids != [] do
      Repo.delete_all(Queries.stale_dialogue_item_dependencies(dialogue_id, stale_item_ids))
    end

    for item_id <- desired_item_ids -- existing_item_ids do
      Repo.insert!(%DialogueItemDependency{dialogue_id: dialogue_id, item_id: item_id})
    end
  end

  defp sync_dialogue_grammar_dependencies!(dialogue_id, desired_point_ids) do
    existing_point_ids = Queries.dialogue_grammar_dependency_ids(dialogue_id) |> Repo.all()
    stale_point_ids = existing_point_ids -- desired_point_ids

    if stale_point_ids != [] do
      Repo.delete_all(Queries.stale_dialogue_grammar_dependencies(dialogue_id, stale_point_ids))
    end

    for point_id <- desired_point_ids -- existing_point_ids do
      Repo.insert!(%DialogueGrammarDependency{
        dialogue_id: dialogue_id,
        grammar_point_id: point_id
      })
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
