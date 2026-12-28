defmodule Hanguko.Content.Importer.Planner do
  @moduledoc """
  Diffs validated content packs against existing database state to construct an import plan.

  This module is pure: it takes the validated pack data and the current curriculum
  rows from the database, builds Ecto changesets, and verifies uniqueness and changeset
  validity without performing any database I/O directly.
  """
  alias Ecto.Changeset
  alias Hanguko.Content.{Deck, GrammarPoint, Item, Reading}
  alias Hanguko.Content.Importer.Pack

  @doc """
  Builds changesets for each pack and validates them against existing database state.

  Checks for duplicate deck slugs, grammar slugs, item keys, reading slugs, and changeset errors.
  Returns `{:ok, planned_packs}` or `{:error, messages}`.
  """
  def plan(packs, existing \\ %{decks: %{}, items: %{}, grammar_points: %{}, readings: %{}}) do
    existing_decks = Map.get(existing, :decks, %{})
    existing_items = Map.get(existing, :items, %{})
    existing_points = Map.get(existing, :grammar_points, %{})
    existing_readings = Map.get(existing, :readings, %{})

    item_changesets = fn built ->
      for {label, attrs, []} <- built do
        {label, Item.import_changeset(existing_items[attrs["source_key"]] || %Item{}, attrs)}
      end
    end

    full_deck_packs =
      Enum.filter(packs, fn pack ->
        is_binary(pack.deck["title"]) or pack.items != [] or pack.grammar != []
      end)

    defined_slugs =
      MapSet.new(Map.keys(existing_decks) ++ Enum.map(full_deck_packs, & &1.slug))

    planned =
      Enum.map(packs, fn pack ->
        deck_cs =
          if is_nil(pack.deck["title"]) and pack.items == [] and pack.grammar == [] do
            nil
          else
            Deck.import_changeset(existing_decks[pack.slug] || %Deck{}, pack.deck)
          end

        grammar =
          for point <- pack.grammar, point.attrs do
            existing_point = existing_points[point.slug] || %GrammarPoint{}

            %{
              label: point.label,
              slug: point.slug,
              point: GrammarPoint.import_changeset(existing_point, point.attrs),
              examples: item_changesets.(point.examples)
            }
          end

        readings =
          for reading <- Pack.all_readings(pack), reading.attrs do
            existing_reading = existing_readings[reading.slug] || %Reading{}

            %{
              label: reading.label,
              slug: reading.slug,
              reading: Reading.import_changeset(existing_reading, reading.attrs)
            }
          end

        %{
          file: pack.file,
          slug: pack.slug,
          deck: deck_cs,
          items: item_changesets.(pack.items),
          grammar: grammar,
          readings: readings
        }
      end)

    missing_deck_errors =
      packs
      |> Enum.filter(fn p -> is_nil(p.deck["title"]) and p.items == [] and p.grammar == [] end)
      |> Enum.reject(fn p -> MapSet.member?(defined_slugs, p.slug) end)
      |> Enum.map(fn p -> "#{p.file}: deck #{inspect(p.slug)} does not exist" end)

    errors =
      duplicates(Enum.map(full_deck_packs, & &1.slug), "deck slug") ++
        duplicates(for(pack <- packs, point <- pack.grammar, do: point.slug), "grammar slug") ++
        duplicates(Pack.all_reading_slugs(packs), "reading slug") ++
        duplicates(Pack.all_source_keys(packs), "item key") ++
        missing_deck_errors ++
        Enum.flat_map(planned, fn pack ->
          if(pack.deck, do: changeset_errors(pack.deck, "#{pack.file}: deck"), else: []) ++
            Enum.flat_map(pack.grammar, fn point ->
              changeset_errors(point.point, point.label)
            end) ++
            Enum.flat_map(pack.readings, fn reading ->
              changeset_errors(reading.reading, reading.label)
            end) ++
            Enum.flat_map(Pack.all_items(pack), fn {label, cs} ->
              changeset_errors(cs, label)
            end)
        end)

    case errors do
      [] -> {:ok, planned}
      errors -> {:error, errors}
    end
  end

  defp duplicates(values, what) do
    values
    |> Enum.frequencies()
    |> Enum.filter(fn {_, count} -> count > 1 end)
    |> Enum.map(fn {value, _} ->
      "duplicate #{what} #{inspect(value)} (add an explicit `key` to one of them)"
    end)
  end

  defp changeset_errors(%Changeset{valid?: true}, _label), do: []

  defp changeset_errors(changeset, label) do
    changeset
    |> Changeset.traverse_errors(fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", fn _ -> format_value(value) end)
      end)
    end)
    |> Enum.map(fn {field, messages} -> "#{label}: #{field} #{Enum.join(messages, ", ")}" end)
  end

  defp format_value(value) when is_binary(value) or is_number(value) or is_atom(value),
    do: to_string(value)

  defp format_value(value), do: inspect(value)
end
