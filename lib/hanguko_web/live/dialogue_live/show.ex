defmodule HangukoWeb.DialogueLive.Show do
  @moduledoc """
  Displays a dialogue for reading and listening comprehension practice.

  A dialogue is gated on its dependencies: until every vocabulary item and
  grammar point it declares is in the learner's Learned State, the page
  shows what still needs learning instead of the conversation. The rule
  itself — and the permanence of a completion — is `Hanguko.Progress`'s,
  stated in its moduledoc; the page's half of it lives in
  `HangukoWeb.Live.ComprehensionCompletion`.

  The conversation is rendered line by line, each line wearing its speaker's
  badge — a persona-colored chip naming the speaker — so turn-taking is easy
  to follow. Every line carries a speak button playing the clip pre-generated
  for that line's text in that speaker's Voice Mapping voice; clips are looked
  up once per distinct speaker voice on mount, since a clip's key includes the
  voice.

  A line whose clip is not stored yet falls back to the browser's own speech,
  deliberately skipping the server-synthesis step other pages offer: on-demand
  synthesis speaks with the configured default voice, not the speaker's
  persona, and a clip recorded under the wrong voice is one this page would
  never look up. Dialogue audio is pre-rendered by `mix hanguko.audio.generate`
  after every content import.

  English translations start hidden so the dialogue can be self-tested
  before translation aids are revealed; one global toggle reveals or hides
  every line that carries a translation. A dialogue without any translations
  renders no toggle at all. Visibility lives in a socket assign, not the
  URL, so the toggle never survives a reload or a navigation away and back.

  A mark-complete control records when a learner finished the dialogue.
  Anonymous visitors see the control and are sent to the log-in page when
  they use it. Marking a locked dialogue complete is refused even if the
  event is sent directly.
  """
  use HangukoWeb, :live_view

  alias Hanguko.{Audio, Content}
  alias HangukoWeb.Live.ComprehensionCompletion
  alias HangukoWeb.Live.PerUserAction
  import HangukoWeb.StudyComponents, only: [complete_control: 1, locked_panel: 1]

  # One color per speaker, assigned by the speaker's place among the
  # dialogue's speakers, so each persona is worn consistently across its
  # lines. Cycled for dialogues with more speakers than colors.
  @speaker_colors [
    "bg-primary/10 text-primary",
    "bg-secondary/10 text-secondary",
    "bg-success/15 text-success",
    "bg-warning/15 text-warning",
    "bg-info/10 text-info",
    "bg-error/10 text-error"
  ]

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
            <h1 id="dialogue-title" class="text-3xl font-bold tracking-tight">
              {@dialogue.title}
              <.korean
                :if={@dialogue.title_ko}
                id="dialogue-title-ko"
                class="ml-2 text-2xl font-medium text-base-content/60"
              >
                {@dialogue.title_ko}
              </.korean>
            </h1>
            <p class="mt-1 text-sm text-base-content/50">
              Deck:
              <.link navigate={~p"/decks/#{@deck.slug}"} class="hover:underline">
                {@deck.title}
              </.link>
              · Level {@dialogue.level} · {length(@dialogue.lines)} lines
            </p>
            <.complete_control
              :if={not @locked}
              id="dialogue-complete-control"
              kind="dialogue"
              completed={@completed}
            />
          </div>
        </header>

        <%= if @locked do %>
          <.locked_panel kind="dialogue" unmet={@unmet} />
        <% else %>
          <div :if={@translatable_indices != []} class="mt-4 flex items-center justify-between">
            <button
              type="button"
              id="toggle-translations"
              aria-pressed={to_string(@translations_visible?)}
              phx-click="toggle_all_translations"
              class="inline-flex cursor-pointer items-center gap-1.5 rounded-field border border-base-300 bg-base-100 px-3 py-1.5 text-sm text-base-content/70 transition hover:bg-base-200 hover:text-base-content"
            >
              <.icon
                name={if(@translations_visible?, do: "hero-eye-slash", else: "hero-eye")}
                class="size-4"
              />
              {if @translations_visible?, do: "Hide translations", else: "Show translations"}
            </button>
          </div>

          <article id="dialogue-content" class="mt-6 space-y-3">
            <div
              :for={{line, index} <- Enum.with_index(@dialogue.lines)}
              id={"dialogue-line-#{index}"}
              class="rounded-box border border-base-300 bg-base-100/50 p-4 sm:p-5"
            >
              <div class="flex items-center justify-between gap-3">
                <span
                  id={"speaker-badge-#{index}"}
                  class={[
                    "inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-semibold whitespace-nowrap",
                    speaker_color(@dialogue, line["speaker"])
                  ]}
                >
                  {speaker_name(@dialogue, line["speaker"])}
                </span>

                <.speak_button
                  id={"line-#{index}-speak"}
                  text={line["korean"]}
                  audio={Map.get(@line_audio, index)}
                  size="sm"
                />
              </div>

              <.korean class="mt-2 block text-lg leading-relaxed sm:text-xl">
                {line["korean"]}
              </.korean>

              <p
                :if={@translations_visible? and translatable?(line)}
                id={"translation-#{index}"}
                class="mt-2 border-t border-base-200 pt-2 text-sm leading-relaxed text-base-content/70 sm:text-base"
              >
                {line["translation"]}
              </p>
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
    dialogue = Content.get_dialogue_by_slug!(slug)
    completed = ComprehensionCompletion.completed?(scope, "dialogue", dialogue)
    unmet = ComprehensionCompletion.unmet_for(scope, "dialogue", dialogue)

    translatable =
      dialogue.lines
      |> Enum.with_index()
      |> Enum.filter(fn {line, _index} -> translatable?(line) end)
      |> Enum.map(&elem(&1, 1))

    {:ok,
     socket
     |> assign(:page_title, dialogue.title)
     |> assign(:dialogue, dialogue)
     |> assign(:deck, dialogue.deck)
     |> assign(:translatable_indices, translatable)
     |> assign(:translations_visible?, false)
     |> assign(:line_audio, line_audio(dialogue))
     |> assign(:completed, completed)
     |> assign(:unmet, unmet)
     |> assign(:locked, not completed and unmet.unmet?)}
  end

  @impl true
  def handle_event("toggle_all_translations", _params, socket) do
    {:noreply, assign(socket, :translations_visible?, not socket.assigns.translations_visible?)}
  end

  def handle_event(event, _params, %{assigns: %{current_scope: nil}} = socket)
      when event in ~w(mark_dialogue_complete unmark_dialogue_complete) do
    PerUserAction.require_scope(socket)
  end

  def handle_event("mark_dialogue_complete", _params, socket),
    do: ComprehensionCompletion.mark_complete(socket, "dialogue", socket.assigns.dialogue)

  def handle_event("unmark_dialogue_complete", _params, socket),
    do: ComprehensionCompletion.unmark_complete(socket, "dialogue", socket.assigns.dialogue)

  # The stored clip of every line, by line position. A clip's key includes
  # the voice, so the lookup goes out once per distinct speaker voice rather
  # than once per line; a line whose speaker declares no voice falls back to
  # the configured default voice.
  defp line_audio(dialogue) do
    dialogue.lines
    |> Enum.with_index()
    |> Enum.group_by(fn {line, _index} -> speaker_voice(dialogue.speakers, line["speaker"]) end)
    |> Enum.reduce(%{}, fn {voice, grouped}, acc ->
      texts = Enum.map(grouped, fn {line, _index} -> line["korean"] end)
      stored = Audio.urls_for(texts, voice_opts(voice))

      Enum.reduce(grouped, acc, fn {line, index}, acc ->
        case Map.fetch(stored, line["korean"]) do
          {:ok, url} -> Map.put(acc, index, url)
          :error -> acc
        end
      end)
    end)
  end

  defp speaker_voice(speakers, speaker) do
    case get_in(speakers, [speaker, "voice"]) do
      voice when is_binary(voice) and voice != "" -> voice
      _other -> nil
    end
  end

  defp voice_opts(nil), do: []
  defp voice_opts(voice), do: [voice: voice]

  defp speaker_name(dialogue, speaker),
    do: get_in(dialogue.speakers, [speaker, "name"]) || speaker

  # The speaker's place among the dialogue's speakers, in a stable order,
  # picks the persona's color.
  defp speaker_color(dialogue, speaker) do
    index =
      dialogue.speakers
      |> Map.keys()
      |> Enum.sort()
      |> Enum.find_index(&(&1 == speaker))

    Enum.at(@speaker_colors, rem(index || 0, length(@speaker_colors)))
  end

  defp translatable?(%{"translation" => t}) when is_binary(t), do: String.trim(t) != ""
  defp translatable?(_), do: false
end
