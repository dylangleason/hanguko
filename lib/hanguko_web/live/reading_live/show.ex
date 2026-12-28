defmodule HangukoWeb.ReadingLive.Show do
  @moduledoc """
  Displays a reading for comprehension practice.

  Learners can read formatted Korean paragraphs, toggle English translations
  visible or hidden, and mark the reading as completed.
  """
  use HangukoWeb, :live_view

  alias Hanguko.{Content, Progress}
  alias HangukoWeb.Live.PerUserAction

  @impl true
  def render(assigns) do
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
              <.link navigate={~p"/decks/#{@deck.slug}"} class="hover:underline">{@deck.title}</.link>
              · Level {@reading.level} · {length(@reading.paragraphs)} paragraphs
            </p>
          </div>

          <div class="flex items-center gap-3">
            <button
              type="button"
              id="mark-complete"
              phx-click="mark_complete"
              class={[
                "inline-flex cursor-pointer items-center gap-1.5 rounded-field px-3.5 py-2 text-sm font-semibold transition",
                if(@completed,
                  do: "cursor-default bg-success/15 text-success",
                  else: "bg-primary text-primary-content shadow-sm hover:brightness-110"
                )
              ]}
            >
              <.icon
                name={if(@completed, do: "hero-check-circle", else: "hero-check")}
                class="size-4"
              />
              {if @completed, do: "Completed", else: "Mark complete"}
            </button>
          </div>
        </header>

        <div :if={@translatable_indices != []} class="mt-4 flex items-center justify-between">
          <button
            type="button"
            id="toggle-translations"
            phx-click="toggle_all_translations"
            class="inline-flex cursor-pointer items-center gap-1.5 rounded-field border border-base-300 bg-base-100 px-3 py-1.5 text-sm text-base-content/70 transition hover:bg-base-200 hover:text-base-content"
          >
            <.icon
              name={
                if(all_translations_visible?(@revealed_indices, @translatable_indices),
                  do: "hero-eye-slash",
                  else: "hero-eye"
                )
              }
              class="size-4"
            />
            {if all_translations_visible?(@revealed_indices, @translatable_indices),
              do: "Hide translations",
              else: "Show translations"}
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

            <div :if={paragraph["translation"]} class="mt-3 border-t border-base-200 pt-3">
              <button
                type="button"
                id={"toggle-translation-#{index}"}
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
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    scope = socket.assigns.current_scope
    reading = Content.get_reading_by_slug!(slug, scope)

    translatable =
      reading.paragraphs
      |> Enum.with_index()
      |> Enum.filter(fn {p, _idx} -> is_binary(p["translation"]) and p["translation"] != "" end)
      |> Enum.map(&elem(&1, 1))

    {:ok,
     socket
     |> assign(:page_title, reading.title)
     |> assign(:reading, reading)
     |> assign(:deck, reading.deck)
     |> assign(:completed, Progress.reading_completed?(scope, reading))
     |> assign(:translatable_indices, translatable)
     |> assign(:revealed_indices, MapSet.new())}
  end

  @impl true
  def handle_event("mark_complete", _params, %{assigns: %{current_scope: nil}} = socket) do
    PerUserAction.require_scope(socket)
  end

  def handle_event("mark_complete", _params, socket) do
    %{current_scope: scope, reading: reading, completed: completed} = socket.assigns

    unless completed do
      {:ok, _} = Progress.mark_reading_completed(scope, reading)
    end

    {:noreply, assign(socket, :completed, true)}
  end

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
    index = String.to_integer(index_str)
    revealed = socket.assigns.revealed_indices

    new_revealed =
      if MapSet.member?(revealed, index) do
        MapSet.delete(revealed, index)
      else
        MapSet.put(revealed, index)
      end

    {:noreply, assign(socket, :revealed_indices, new_revealed)}
  end

  defp all_translations_visible?(_revealed, []), do: false

  defp all_translations_visible?(revealed, translatable) do
    Enum.all?(translatable, &MapSet.member?(revealed, &1))
  end
end
