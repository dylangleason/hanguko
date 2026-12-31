defmodule HangukoWeb.ReadingLive.Show do
  @moduledoc """
  Displays a reading for comprehension practice.

  A reading is gated on its dependencies: until every vocabulary item and
  grammar point it declares is in the learner's Learned State (see
  `Hanguko.Progress`), the page shows what still needs learning instead of
  the text. A reading the learner has already completed stays readable even
  if a dependency later regresses — completion is permanent.

  Learners read formatted Korean paragraphs and return to the parent deck.
  English translations start hidden so the passage can be self-tested before
  translation aids are revealed. Two controls reveal them again:

    * a global toggle reveals or hides every paragraph that carries a
      translation. It shows all translations unless every translatable
      paragraph is already revealed, then hides all of them
    * a per-paragraph toggle reveals or hides a single translation, so
      learners can check themselves paragraph by paragraph

  Only paragraphs whose `translation` is a non-blank string count as
  translatable: they get a control, and the global toggle only ever touches
  those. A reading without any translations renders no toggles at all.

  Visibility lives in socket assigns (`revealed_indices`), not the URL, so
  toggles never survive a reload or a navigation away and back.

  A mark-complete control records when a learner finished the reading.
  Anonymous visitors see the control and are sent to the log-in page when
  they use it. Marking a locked reading complete is refused even if the
  event is sent directly.
  """
  use HangukoWeb, :live_view

  alias Hanguko.{Content, Progress}
  alias Hanguko.Content.Item
  alias HangukoWeb.Live.PerUserAction
  import HangukoWeb.StudyComponents, only: [reading_complete_control: 1]

  @impl true
  def render(assigns) do
    all_visible? =
      all_translations_visible?(assigns.revealed_indices, assigns.translatable_indices)

    assigns = assign(assigns, :all_visible?, all_visible?)

    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
      section={to_string(@deck.kind)}
    >
      <div class="mx-auto max-w-3xl">
        <.link
          navigate={~p"/decks/#{@deck.slug}"}
          id="back-to-deck"
          class="-my-1.5 inline-flex items-center gap-1 py-1.5 text-sm text-base-content/60 transition hover:text-base-content"
        >
          <.icon name="hero-arrow-left" class="size-4" /> {@deck.title}
        </.link>

        <header class="mt-4 flex flex-wrap items-start justify-between gap-4 border-b border-base-300 pb-6">
          <div class="min-w-0">
            <h1 id="reading-title" class="text-3xl font-bold tracking-tight">
              {@reading.title}
              <.korean
                :if={@reading.title_ko}
                id="reading-title-ko"
                class="ml-2 text-2xl font-medium text-base-content/60"
              >
                {@reading.title_ko}
              </.korean>
            </h1>
            <p class="mt-1 text-sm text-base-content/50">
              Deck:
              <.link navigate={~p"/decks/#{@deck.slug}"} class="hover:underline">
                {@deck.title}
              </.link>
              · Level {@reading.level} · {length(@reading.paragraphs)} paragraphs
            </p>
            <.reading_complete_control
              :if={not @locked}
              id="reading-complete-control"
              reading={@reading}
              completed={@completed}
            />
          </div>
        </header>

        <%= if @locked do %>
          <section
            id="reading-locked"
            class="mt-6 rounded-box border border-base-300 bg-base-100 p-6"
          >
            <div class="flex items-center gap-3">
              <span
                class="flex size-10 shrink-0 items-center justify-center rounded-full bg-base-200 text-base-content/60"
                aria-hidden="true"
              >
                <.icon name="hero-lock-closed" class="size-5" />
              </span>
              <div>
                <h2 class="font-semibold">This reading is locked</h2>
                <p class="text-sm text-base-content/60">
                  Learn the words and grammar it uses and it unlocks on its own.
                </p>
              </div>
            </div>

            <div id="reading-dependencies" class="mt-5">
              <h3 class="text-xs font-semibold tracking-wide text-base-content/50 uppercase">
                What you need first
              </h3>
              <ul class="mt-2 space-y-1.5">
                <li
                  :for={item <- @unmet.items}
                  id={"dependency-item-#{item.id}"}
                  class="flex items-baseline gap-2 text-sm"
                >
                  <.icon name="hero-academic-cap" class="size-4 shrink-0 text-base-content/40" />
                  <.korean class="font-medium">{item.korean}</.korean>
                  <span class="text-base-content/60">
                    {Enum.join(Item.meanings(item), ", ")}
                  </span>
                </li>
                <li
                  :for={point <- @unmet.grammar_points}
                  id={"dependency-grammar-#{point.id}"}
                  class="flex items-baseline gap-2 text-sm"
                >
                  <.icon name="hero-academic-cap" class="size-4 shrink-0 text-base-content/40" />
                  <span class="font-medium">{point.title}</span>
                  <span class="text-base-content/60">{point.pattern}</span>
                </li>
              </ul>
            </div>
          </section>
        <% else %>
          <div :if={@translatable_indices != []} class="mt-4 flex items-center justify-between">
            <button
              type="button"
              id="toggle-translations"
              aria-pressed={to_string(@all_visible?)}
              phx-click="toggle_all_translations"
              class="inline-flex cursor-pointer items-center gap-1.5 rounded-field border border-base-300 bg-base-100 px-3 py-1.5 text-sm text-base-content/70 transition hover:bg-base-200 hover:text-base-content"
            >
              <.icon name={if(@all_visible?, do: "hero-eye-slash", else: "hero-eye")} class="size-4" />
              {if @all_visible?, do: "Hide translations", else: "Show translations"}
            </button>
          </div>

          <article id="reading-content" class="mt-6 space-y-6">
            <div
              :for={{paragraph, index} <- Enum.with_index(@reading.paragraphs)}
              id={"paragraph-#{index}"}
              class="rounded-box border border-base-300 bg-base-100/50 p-5 transition hover:border-base-content/20"
            >
              <.korean class="block text-xl leading-relaxed sm:text-2xl">
                {paragraph["korean"]}
              </.korean>

              <div :if={translatable?(paragraph)} class="mt-3 border-t border-base-200 pt-3">
                <button
                  type="button"
                  id={"toggle-translation-#{index}"}
                  aria-pressed={to_string(MapSet.member?(@revealed_indices, index))}
                  phx-click="toggle_paragraph_translation"
                  phx-value-index={index}
                  class="inline-flex cursor-pointer items-center gap-1 text-xs text-base-content/50 transition hover:text-base-content/80"
                >
                  <.icon name="hero-language" class="size-3.5" />
                  {if MapSet.member?(@revealed_indices, index),
                    do: "Hide translation",
                    else: "Show translation"}
                </button>

                <p
                  :if={MapSet.member?(@revealed_indices, index)}
                  id={"translation-#{index}"}
                  class="mt-1.5 text-sm leading-relaxed text-base-content/70 sm:text-base"
                >
                  {paragraph["translation"]}
                </p>
              </div>
            </div>
          </article>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    scope = socket.assigns.current_scope
    reading = Content.get_reading_by_slug!(slug)
    completed = Progress.reading_completed?(scope, reading)
    unmet = unmet_for(scope, reading)

    translatable =
      reading.paragraphs
      |> Enum.with_index()
      |> Enum.filter(fn {p, _idx} -> translatable?(p) end)
      |> Enum.map(&elem(&1, 1))

    {:ok,
     socket
     |> assign(:page_title, reading.title)
     |> assign(:reading, reading)
     |> assign(:deck, reading.deck)
     |> assign(:translatable_indices, translatable)
     |> assign(:revealed_indices, MapSet.new())
     |> assign(:completed, completed)
     |> assign(:unmet, unmet)
     |> assign(:locked, not completed and unmet.unmet?)}
  end

  @impl true
  def handle_event("toggle_all_translations", _params, socket) do
    translatable = socket.assigns.translatable_indices
    revealed = socket.assigns.revealed_indices

    new_revealed =
      if all_translations_visible?(revealed, translatable) do
        MapSet.new()
      else
        MapSet.new(translatable)
      end

    {:noreply, assign(socket, :revealed_indices, new_revealed)}
  end

  def handle_event("toggle_paragraph_translation", %{"index" => index_str}, socket) do
    case Integer.parse(to_string(index_str)) do
      {index, ""} ->
        revealed = socket.assigns.revealed_indices

        new_revealed =
          if MapSet.member?(revealed, index) do
            MapSet.delete(revealed, index)
          else
            MapSet.put(revealed, index)
          end

        {:noreply, assign(socket, :revealed_indices, new_revealed)}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event(event, _params, %{assigns: %{current_scope: nil}} = socket)
      when event in ~w(mark_reading_complete unmark_reading_complete) do
    PerUserAction.require_scope(socket)
  end

  def handle_event("mark_reading_complete", _params, socket) do
    %{assigns: %{current_scope: scope, reading: reading}} = socket

    cond do
      locked?(scope, reading) ->
        {:noreply,
         put_flash(socket, :error, "This reading is locked until you've learned what it uses.")}

      true ->
        case Progress.mark_reading_complete(scope, reading, DateTime.utc_now(:second)) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:completed, true)
             |> put_flash(:info, "Reading marked as complete.")}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Could not mark the reading complete.")}
        end
    end
  end

  def handle_event("unmark_reading_complete", _params, socket) do
    %{assigns: %{current_scope: scope, reading: reading}} = socket

    case Progress.unmark_reading_complete(scope, reading) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:completed, false)
         # Without the completion the lock applies again, if dependencies
         # are still unmet.
         |> assign(:unmet, unmet_for(scope, reading))
         |> assign(:locked, locked?(scope, reading))
         |> put_flash(:info, "Reading completion removed.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not remove the reading completion.")}
    end
  end

  # A reading is locked while any dependency is outside the Learned State,
  # unless the learner has already completed it: completed readings stay
  # readable even when a dependency later regresses.
  defp locked?(scope, reading) do
    not Progress.reading_completed?(scope, reading) and unmet_for(scope, reading).unmet?
  end

  defp unmet_for(scope, reading) do
    Progress.unmet_reading_dependencies(scope, [reading]) |> Map.fetch!(reading.id)
  end

  defp all_translations_visible?(revealed, translatable) do
    translatable != [] and Enum.all?(translatable, &MapSet.member?(revealed, &1))
  end

  defp translatable?(%{"translation" => t}) when is_binary(t), do: String.trim(t) != ""
  defp translatable?(_), do: false
end
