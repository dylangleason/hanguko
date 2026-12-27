defmodule Hanguko.Content.Importer.Pack do
  @moduledoc """
  Traversal and inspection helpers for content packs across importer passes.
  """
  alias Ecto.Changeset

  @doc """
  Returns all items in a pack — plain items and grammar examples alike.

  Works whether items are built item tuples `{label, attrs, errors}` or
  changeset tuples `{label, changeset}`.
  """
  def all_items(%{items: items, grammar: grammar}) do
    items ++ Enum.flat_map(grammar, & &1.examples)
  end

  @doc """
  Extracts the `source_key` from an item tuple or map/changeset.
  """
  def source_key({_label, %{"source_key" => key}, _errors}), do: key
  def source_key({_label, %Changeset{} = cs}), do: Changeset.get_field(cs, :source_key)
  def source_key(%{"source_key" => key}), do: key
  def source_key(%Changeset{} = cs), do: Changeset.get_field(cs, :source_key)

  @doc """
  Gathers all source keys across a list of packs.
  """
  def all_source_keys(packs) do
    for pack <- packs,
        item <- all_items(pack),
        do: source_key(item)
  end
end
