defmodule Hanguko.Content.Importer.Planner do
  @moduledoc """
  Diffs validated content packs against existing database state to construct an import plan.

  This module is pure: it takes the validated pack data and the current curriculum
  rows from the database, builds Ecto changesets, and verifies uniqueness and changeset
  validity without performing any database I/O directly.
  """
  alias Ecto.Changeset
  alias Hanguko.Content.{Deck, GrammarPoint, Item}
  alias Hanguko.Content.Importer.Pack

  @doc """
  Builds changesets for each pack and validates them against existing database state.

  Checks for duplicate deck slugs, grammar slugs, item keys, and changeset errors.
  Returns `{:ok, planned_packs}` or `{:error, messages}`.
  """
  def plan(packs, existing \\ %{decks: %{}, items: %{}, grammar_points: %{}}) do
    existing_decks = Map.get(existing, :decks, %{})
    existing_items = Map.get(existing, :items, %{})
    existing_points = Map.get(existing, :grammar_points, %{})

    item_changesets = fn built ->
      for {label, attrs, []} <- built do
        {label, Item.import_changeset(existing_items[attrs["source_key"]] || %Item{}, attrs)}
      end
    end

    planned =
      Enum.map(packs, fn pack ->
        deck = Deck.import_changeset(existing_decks[pack.slug] || %Deck{}, pack.deck)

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

        %{
          file: pack.file,
          slug: pack.slug,
          deck: deck,
          items: item_changesets.(pack.items),
          grammar: grammar
        }
      end)

    errors =
      duplicates(Enum.map(packs, & &1.slug), "deck slug") ++
        duplicates(for(pack <- packs, point <- pack.grammar, do: point.slug), "grammar slug") ++
        duplicates(Pack.all_source_keys(packs), "item key") ++
        Enum.flat_map(planned, fn pack ->
          changeset_errors(pack.deck, "#{pack.file}: deck") ++
            Enum.flat_map(pack.grammar, fn point ->
              changeset_errors(point.point, point.label)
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
