defmodule Hanguko.Content.Importer.Applier do
  @moduledoc """
  Applies an import plan within a database transaction.
  """
  alias Ecto.Changeset
  alias Hanguko.Repo
  alias Hanguko.Content.{Deck, Queries}
  alias Hanguko.Content.Importer.Pack

  @empty_stats %{created: 0, updated: 0, unchanged: 0, retired: 0}

  @doc """
  Applies the planned changesets inside a single transaction and marks missing rows as retired.

  Returns `{:ok, %{decks: stats, items: stats, grammar_points: stats, readings: stats}}`.
  """
  def apply_plan(planned) do
    Repo.transact(fn ->
      empty = %{
        decks: @empty_stats,
        items: @empty_stats,
        grammar_points: @empty_stats,
        readings: @empty_stats
      }

      {stats, _saved_decks} =
        Enum.reduce(planned, {empty, %{}}, fn pack, {stats, decks_by_slug} ->
          {deck, stats, decks_by_slug} =
            if pack.deck do
              {deck_result, saved_deck} = save(pack.deck)

              {saved_deck, bump(stats, :decks, deck_result),
               Map.put(decks_by_slug, pack.slug, saved_deck)}
            else
              resolved_deck =
                decks_by_slug[pack.slug] || Repo.get_by!(Deck, slug: pack.slug)

              {resolved_deck, stats, decks_by_slug}
            end

          stats =
            Enum.reduce(pack.items, stats, fn {_label, cs}, stats ->
              {item_result, _item} =
                cs
                |> Changeset.put_change(:deck_id, deck.id)
                # An item outside a `grammar:` block belongs to no point,
                # even if it was one of its examples before.
                |> Changeset.put_change(:grammar_point_id, nil)
                |> save()

              bump(stats, :items, item_result)
            end)

          stats =
            Enum.reduce(pack.grammar, stats, fn point, stats ->
              {point_result, saved} = save(Changeset.put_change(point.point, :deck_id, deck.id))
              stats = bump(stats, :grammar_points, point_result)

              Enum.reduce(point.examples, stats, fn {_label, cs}, stats ->
                {item_result, _item} =
                  cs
                  |> Changeset.put_change(:deck_id, deck.id)
                  |> Changeset.put_change(:grammar_point_id, saved.id)
                  |> save()

                bump(stats, :items, item_result)
              end)
            end)

          stats =
            Enum.reduce(Pack.all_readings(pack), stats, fn reading, stats ->
              {reading_result, _saved} =
                save(Changeset.put_change(reading.reading, :deck_id, deck.id))

              bump(stats, :readings, reading_result)
            end)

          {stats, decks_by_slug}
        end)

      defined_deck_slugs =
        planned
        |> Enum.filter(& &1.deck)
        |> Enum.map(& &1.slug)

      point_slugs = for pack <- planned, point <- pack.grammar, do: point.slug
      reading_slugs = Pack.all_reading_slugs(planned)
      keys = Pack.all_source_keys(planned)

      now = DateTime.utc_now(:second)

      retire = [set: [retired: true, updated_at: now]]
      {retired_decks, _} = Repo.update_all(Queries.missing_decks(defined_deck_slugs), retire)
      {retired_items, _} = Repo.update_all(Queries.missing_items(keys), retire)
      {retired_points, _} = Repo.update_all(Queries.missing_grammar_points(point_slugs), retire)
      {retired_readings, _} = Repo.update_all(Queries.missing_readings(reading_slugs), retire)

      {:ok,
       stats
       |> put_in([:decks, :retired], retired_decks)
       |> put_in([:items, :retired], retired_items)
       |> put_in([:grammar_points, :retired], retired_points)
       |> put_in([:readings, :retired], retired_readings)}
    end)
  end

  defp save(%Changeset{data: %{__meta__: %{state: :built}}} = cs),
    do: {:created, Repo.insert!(cs)}

  defp save(%Changeset{changes: changes} = cs) when map_size(changes) == 0,
    do: {:unchanged, cs.data}

  defp save(cs), do: {:updated, Repo.update!(cs)}

  defp bump(stats, table, result), do: update_in(stats, [table, result], &(&1 + 1))
end
