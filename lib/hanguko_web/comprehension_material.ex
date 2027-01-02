defmodule HangukoWeb.ComprehensionMaterial do
  @moduledoc """
  The conventions comprehension material — readings and dialogues — share
  across the web layer: the path each kind is studied at, and the events its
  completion control sends.

  A kind travels through the web layer as the string its components name it
  by (`"reading"`, `"dialogue"`). Those strings used to be interpolated into
  paths and event names in every component and LiveView that renders
  material, so a third kind of material would have meant hunting down every
  interpolation; the conventions now live here once, as clauses per kind.
  """

  @doc """
  The path comprehension material of `kind` with `slug` is studied at.
  """
  def path("reading", slug), do: "/readings/#{slug}"
  def path("dialogue", slug), do: "/dialogues/#{slug}"

  @doc """
  The event that marks material of `kind` complete.
  """
  def mark_event("reading"), do: "mark_reading_complete"
  def mark_event("dialogue"), do: "mark_dialogue_complete"

  @doc """
  The event that removes material of `kind`'s completion.
  """
  def unmark_event("reading"), do: "unmark_reading_complete"
  def unmark_event("dialogue"), do: "unmark_dialogue_complete"
end
