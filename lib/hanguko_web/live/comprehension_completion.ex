defmodule HangukoWeb.Live.ComprehensionCompletion do
  @moduledoc """
  The mark/unmark-complete event handling and the lock state the reading and
  dialogue show pages share, so the two pages behave identically and a third
  kind of comprehension material adds dispatch clauses here rather than a
  copy of the handlers.

  The lock rule itself — material stays locked while any dependency it
  declares is outside the learner's Learned State, and a completion is
  permanent — is `Hanguko.Progress`'s, stated in its moduledoc; this module
  only wires that rule to a page's socket assigns and flashes. The
  anonymous-visitor redirect these events send is
  `HangukoWeb.Live.PerUserAction.require_scope/1`, called from each page's
  `handle_event` clause matched on `current_scope: nil`.
  """
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Hanguko.Progress

  @doc """
  Handles a `mark_<kind>_complete` event for `material`: refuses while the
  material is locked, otherwise records the completion and updates the
  socket's `:completed` assign. Returns the LiveView tuple.
  """
  def mark_complete(socket, kind, material) do
    %{assigns: %{current_scope: scope}} = socket

    cond do
      locked?(scope, kind, material) ->
        {:noreply,
         put_flash(socket, :error, "This #{kind} is locked until you've learned what it uses.")}

      true ->
        case complete(scope, kind, material) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:completed, true)
             |> put_flash(:info, "#{label(kind)} marked as complete.")}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Could not mark the #{kind} complete.")}
        end
    end
  end

  @doc """
  Handles a `unmark_<kind>_complete` event for `material`: removes the
  completion and restores the lock state it was hiding, if the dependencies
  are still unmet. Returns the LiveView tuple.
  """
  def unmark_complete(socket, kind, material) do
    %{assigns: %{current_scope: scope}} = socket

    case uncomplete(scope, kind, material) do
      {:ok, _} ->
        # Without the completion the lock applies again, if dependencies are
        # still unmet. The unmet dependencies are computed once and the lock
        # derived from them, not queried a second time.
        unmet = unmet_for(scope, kind, material)

        {:noreply,
         socket
         |> assign(:completed, false)
         |> assign(:unmet, unmet)
         |> assign(:locked, unmet.unmet?)
         |> put_flash(:info, "#{label(kind)} completion removed.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not remove the #{kind} completion.")}
    end
  end

  @doc """
  Returns `true` if the scope's user has completed `material` of `kind`,
  dispatching to `Hanguko.Progress`'s per-kind check.
  """
  def completed?(scope, kind, material) do
    case kind do
      "reading" -> Progress.reading_completed?(scope, material)
      "dialogue" -> Progress.dialogue_completed?(scope, material)
    end
  end

  @doc """
  The scope's unmet dependencies for `material`, as
  `Hanguko.Progress.unmet_reading_dependencies/2` and friends return them:
  `%{unmet?: boolean, items: [...], grammar_points: [...]}`.
  """
  def unmet_for(scope, kind, material) do
    case kind do
      "reading" ->
        Progress.unmet_reading_dependencies(scope, [material]) |> Map.fetch!(material.id)

      "dialogue" ->
        Progress.unmet_dialogue_dependencies(scope, [material]) |> Map.fetch!(material.id)
    end
  end

  # Material is locked while any dependency is outside the Learned State,
  # unless the learner has already completed it.
  defp locked?(scope, kind, material) do
    not completed?(scope, kind, material) and unmet_for(scope, kind, material).unmet?
  end

  defp complete(scope, "reading", material),
    do: Progress.mark_reading_complete(scope, material, DateTime.utc_now(:second))

  defp complete(scope, "dialogue", material),
    do: Progress.mark_dialogue_complete(scope, material, DateTime.utc_now(:second))

  defp uncomplete(scope, "reading", material),
    do: Progress.unmark_reading_complete(scope, material)

  defp uncomplete(scope, "dialogue", material),
    do: Progress.unmark_dialogue_complete(scope, material)

  defp label("reading"), do: "Reading"
  defp label("dialogue"), do: "Dialogue"
end
