defmodule HangukoWeb.StudyLive do
  @moduledoc """
  A flashcard study session: shows the next card from the study queue,
  reveals the answer, and records the learner's rating.

  With typed answers turned on in the study settings, recall cards ask for
  the Korean to be typed. Checking it reveals the answer along with what was
  wrong, letter by letter (see `Hanguko.Korean.compare_answer/2`), and
  suggests a rating.

  The check suggests a rating but doesn't make it: the learner still presses
  the button. A typo in something they plainly knew shouldn't reset a card,
  and only the learner can tell a typo from a gap in memory.

  Only recall cards take typed answers. A recognition answer is an English
  meaning with several right phrasings, and a cloze has no single string to
  type.
  """
  use HangukoWeb, :live_view

  import HangukoWeb.StudyComponents

  alias Hanguko.{Content, Korean, SRS}
  alias Hanguko.Content.Item
  alias Hanguko.SRS.Queue
  alias HangukoWeb.AudioHook

  # Time spent looking at a card is capped (the learner may have walked away).
  @max_duration_ms 60_000
  # Learning cards are shown up to 20 minutes early (see Queue).
  @learn_ahead_ms 20 * 60 * 1000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={@current_path}>
      <div
        id="study"
        phx-hook="StudyKeys"
        data-revealed={to_string(@revealed)}
        data-key={@entry && card_key(@entry)}
        data-can-undo={to_string(!is_nil(@last_log))}
        data-suggested={suggested_rating(assigns)}
        class="mx-auto max-w-xl"
      >
        <div class="flex items-center justify-between gap-3">
          <.link
            navigate={~p"/dashboard"}
            id="end-session"
            class="-my-1.5 inline-flex items-center gap-1 py-1.5 text-sm text-base-content/60 transition hover:text-base-content"
          >
            <.icon name="hero-arrow-left" class="size-4" />
            {if @deck, do: @deck.title, else: "All decks"}
          </.link>
          <div class="flex items-center gap-3">
            <button
              :if={@last_log}
              type="button"
              id="undo"
              phx-click="undo"
              title="Undo last rating (U)"
              class="inline-flex cursor-pointer items-center gap-1 rounded-field px-2 py-1 text-sm text-base-content/60 transition hover:bg-base-200 hover:text-base-content"
            >
              <.icon name="hero-arrow-uturn-left" class="size-4" /> Undo
            </button>
            <.queue_counts counts={@counts} current={@entry && entry_kind(@entry)} />
          </div>
        </div>

        <%= if @entry do %>
          <.flashcard
            entry={@entry}
            revealed={@revealed}
            settings={@settings}
            audio={@audio}
            remote={@speak_remote?}
            deck_title={@deck_titles[@entry.item.deck_id]}
            typed={typed_answer?(assigns)}
            answer={@answer}
            answer_form={@answer_form}
          />

          <%!-- Downloads the next card's clip while this one is on screen, so
                rating a card doesn't begin with a wait. It has to be in the
                document for that: `preload="auto"` is what does the fetching,
                and `hidden` keeps it out of the page and out of screen
                readers. Only stored clips are pre-fetched; synthesis is not
                started for a card nobody has reached yet. --%>
          <audio :if={@next_audio} id="next-audio" src={@next_audio} preload="auto" hidden></audio>

          <div class="mt-4">
            <%= cond do %>
              <% @revealed -> %>
                <.rating_buttons
                  intervals={@intervals}
                  card_key={card_key(@entry)}
                  suggested={suggested_rating(assigns)}
                />
              <% typed_answer?(assigns) -> %>
                <div class="flex gap-2">
                  <button
                    type="submit"
                    form="answer-form"
                    id="check-answer"
                    class="flex flex-1 cursor-pointer items-center justify-center gap-2 rounded-box bg-base-content py-3.5 font-semibold text-base-100 transition hover:opacity-90 active:scale-[0.99]"
                  >
                    Check <kbd class="hidden text-xs font-normal opacity-60 sm:inline">Enter</kbd>
                  </button>
                  <button
                    type="button"
                    id="show-answer"
                    phx-click="flip"
                    class="cursor-pointer rounded-box border border-base-300 px-5 py-3.5 font-semibold text-base-content/70 transition hover:bg-base-200 hover:text-base-content active:scale-[0.99]"
                  >
                    I don't know
                  </button>
                </div>
              <% true -> %>
                <button
                  type="button"
                  id="show-answer"
                  phx-click="flip"
                  class="flex w-full cursor-pointer items-center justify-center gap-2 rounded-box bg-base-content py-3.5 font-semibold text-base-100 transition hover:opacity-90 active:scale-[0.99]"
                >
                  Show answer <kbd class="hidden text-xs font-normal opacity-60 sm:inline">Space</kbd>
                </button>
            <% end %>
          </div>

          <p class="mt-4 hidden text-center text-xs text-base-content/40 sm:block">
            <%= if typed_answer?(assigns) and not @revealed do %>
              Enter checks your answer · Esc leaves the box for the shortcuts
            <% else %>
              Space shows the answer · 1–4 rate · S plays the sound · U undoes
            <% end %>
          </p>
        <% else %>
          <.session_done
            session={@session}
            next_learning_due={@next_learning_due}
            has_decks={@has_decks}
            limits={@limits}
            settings={@settings}
          />
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(params, _session, socket) do
    scope = socket.assigns.current_scope

    deck = params["deck"] && Content.get_deck_by_slug(params["deck"])
    enrolled = SRS.list_enrolled_decks(scope)

    # Loaded from today's review logs rather than started at zero, so
    # navigating away mid-session and back still shows the whole day's
    # stats at the end, not just what's been reviewed since the remount.
    session =
      SRS.session_progress(scope, DateTime.utc_now(),
        deck: deck,
        settings: socket.assigns.settings
      )

    socket =
      socket
      |> assign(:page_title, "Study")
      |> assign(:deck, deck)
      |> assign(:deck_titles, Map.new(enrolled, &{&1.id, &1.title}))
      |> assign(:has_decks, enrolled != [])
      |> assign(:audio, %{})
      |> assign(:next_audio, nil)
      |> assign(:last_log, nil)
      |> assign(:refresh_timer, nil)
      |> assign(:session, session)

    {:ok, load_next(socket)}
  end

  @impl true
  def handle_event("flip", _params, socket) do
    {:noreply, assign(socket, :revealed, socket.assigns.entry != nil)}
  end

  def handle_event("answer", %{"answer" => params}, socket) do
    %{entry: entry, revealed: revealed} = socket.assigns

    # The key guards against an answer to a card that has since moved on,
    # e.g. a repeated Enter from an input method.
    if typed_answer?(socket.assigns) and not revealed and params["key"] == card_key(entry) do
      text = params["text"] || ""

      # An empty box is the same as "I don't know": nothing to mark.
      answer =
        if Korean.normalize(text) != "" do
          {verdict, diff} = Korean.compare_answer(text, entry.item.korean)
          %{typed: String.trim(text), verdict: verdict, diff: diff}
        end

      {:noreply, assign(socket, revealed: true, answer: answer)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("rate", %{"rating" => rating, "key" => key}, socket) do
    %{entry: entry, revealed: revealed} = socket.assigns

    with true <- revealed and entry != nil and key == card_key(entry),
         {rating, ""} when rating in 1..4 <- Integer.parse(rating) do
      {:noreply, rate(socket, entry, rating)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("undo", _params, %{assigns: %{last_log: nil}} = socket) do
    {:noreply, socket}
  end

  def handle_event("undo", _params, socket) do
    %{current_scope: scope, last_log: log, session: session} = socket.assigns

    case SRS.undo_review(scope, log) do
      {:ok, entry} ->
        session = %{
          session
          | reviewed: session.reviewed - 1,
            ratings: Map.update!(session.ratings, log.rating, &(&1 - 1)),
            duration_ms: session.duration_ms - (log.duration_ms || 0)
        }

        {:noreply,
         socket
         |> assign(:last_log, nil)
         |> assign(:session, session)
         |> assign(:counts, current_queue(socket) |> Queue.counts())
         |> show_entry(entry)}

      {:error, _} ->
        {:noreply,
         socket |> assign(:last_log, nil) |> put_flash(:error, "That rating can't be undone.")}
    end
  end

  @impl true
  def handle_info(:refresh, socket) do
    socket = assign(socket, :refresh_timer, nil)
    {:noreply, if(socket.assigns.entry, do: socket, else: load_next(socket))}
  end

  defp rate(socket, entry, rating) do
    %{current_scope: scope, settings: settings, session: session} = socket.assigns

    duration_ms =
      min(System.monotonic_time(:millisecond) - socket.assigns.shown_at, @max_duration_ms)

    case SRS.review_card(scope, entry, rating, DateTime.utc_now(),
           duration_ms: duration_ms,
           settings: settings
         ) do
      {:ok, log} ->
        session = %{
          session
          | reviewed: session.reviewed + 1,
            ratings: Map.update!(session.ratings, rating, &(&1 + 1)),
            duration_ms: session.duration_ms + duration_ms
        }

        socket |> assign(last_log: log, session: session) |> load_next()

      {:error, :stale} ->
        socket
        |> put_flash(:info, "That card was already studied in another window.")
        |> load_next()
    end
  end

  defp current_queue(socket) do
    %{current_scope: scope, settings: settings, deck: deck} = socket.assigns
    SRS.study_queue(scope, DateTime.utc_now(), settings: settings, deck: deck)
  end

  defp load_next(socket) do
    queue = current_queue(socket)

    socket =
      socket
      |> assign(:counts, Queue.counts(queue))
      |> assign(:next_learning_due, queue.next_learning_due)
      |> assign(:limits, Map.take(queue, [:new_limit_reached, :review_limit_reached]))

    # `Queue.take/2` takes only the current card and the upcoming card whose
    # audio is pre-fetched, avoiding building the rest of the queue.
    case Queue.take(queue, 2) do
      [] -> socket |> assign(entry: nil, revealed: false, answer: nil) |> schedule_refresh(queue)
      [entry] -> show_entry(socket, entry)
      [entry, upcoming] -> show_entry(socket, entry, upcoming)
    end
  end

  defp show_entry(socket, entry, upcoming \\ nil) do
    current_text = Item.speech_text(entry.item)
    next_text = upcoming && Item.speech_text(upcoming.item)

    audio =
      if connected?(socket),
        do: AudioHook.cache_missing(socket.assigns.audio, [current_text, next_text]),
        else: socket.assigns.audio

    socket
    |> assign(:entry, entry)
    |> assign(:audio, audio)
    |> assign(:next_audio, next_text && audio[next_text])
    |> assign(:revealed, false)
    |> assign(:answer, nil)
    |> assign(:answer_form, to_form(%{"text" => ""}, as: :answer))
    |> assign(
      :intervals,
      SRS.preview_intervals(socket.assigns.settings, entry, DateTime.utc_now())
    )
    |> assign(:shown_at, System.monotonic_time(:millisecond))
  end

  # When only learning cards remain for later today, check back when the
  # next one enters the learn-ahead window.
  defp schedule_refresh(socket, %Queue{next_learning_due: nil}), do: socket

  defp schedule_refresh(%{assigns: %{refresh_timer: ref}} = socket, _queue) when ref != nil,
    do: socket

  defp schedule_refresh(socket, %Queue{next_learning_due: due}) do
    if connected?(socket) do
      wait = DateTime.diff(due, DateTime.utc_now(), :millisecond) - @learn_ahead_ms
      ref = Process.send_after(self(), :refresh, wait |> max(1_000) |> min(300_000))
      assign(socket, :refresh_timer, ref)
    else
      socket
    end
  end

  defp entry_kind(%{card: nil}), do: :new
  defp entry_kind(%{card: %{state: :review}}), do: :review
  defp entry_kind(%{card: _}), do: :learning

  defp typed_answer?(%{entry: %{template: :recall}, settings: %{typed_answers: true}}), do: true
  defp typed_answer?(_assigns), do: false

  # A checked answer suggests Again when wrong and Good otherwise. A typed
  # recall card revealed without an answer (an empty box, "I don't know")
  # suggests Again too, so pressing Enter twice can't pass a forgotten card.
  defp suggested_rating(%{answer: %{verdict: :wrong}}), do: 1
  defp suggested_rating(%{answer: %{}}), do: 3

  defp suggested_rating(%{revealed: true} = assigns),
    do: if(typed_answer?(assigns), do: 1)

  defp suggested_rating(_assigns), do: nil
end
