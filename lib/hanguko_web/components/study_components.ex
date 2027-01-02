defmodule HangukoWeb.StudyComponents do
  @moduledoc """
  Components for study sessions and the dashboard.
  """
  use HangukoWeb, :html

  alias Hanguko.Content.Item
  alias HangukoWeb.ComprehensionMaterial

  @doc """
  A stable identifier for a study card entry, matching its item and template.
  """
  def card_key(%{item: item, template: template}), do: "#{item.id}-#{template}"

  @doc """
  Explains that a daily limit is used up while more cards are waiting, with
  a link to change the limits. Renders nothing when no limit was reached.
  """
  attr :id, :string, required: true
  attr :new_limit_reached, :boolean, required: true
  attr :review_limit_reached, :boolean, required: true
  attr :settings, :any, required: true, doc: "the user's study settings"
  attr :class, :any, default: nil

  def limit_notice(assigns) do
    ~H"""
    <div
      :if={@new_limit_reached or @review_limit_reached}
      id={@id}
      class={[
        "flex gap-3 rounded-box border border-info/30 bg-info/10 px-4 py-3 text-left text-sm",
        @class
      ]}
    >
      <.icon name="hero-information-circle" class="mt-0.5 size-5 shrink-0 text-info" />
      <div class="space-y-1">
        <p :if={@new_limit_reached} id={"#{@id}-new"}>
          You've reached today's limit of {format_count(@settings.daily_new_limit, "new card")}.
          More cards from your decks will be introduced tomorrow.
        </p>
        <p :if={@review_limit_reached} id={"#{@id}-review"}>
          You've reached today's limit of {format_count(@settings.daily_review_limit, "review")}.
          The remaining reviews will wait until tomorrow.
        </p>
        <.link
          navigate={~p"/study/settings"}
          class="inline-block font-medium text-info hover:underline"
        >
          Change daily limits
        </.link>
      </div>
    </div>
    """
  end

  @ratings [
    {1, "Again", "bg-error/10 text-error hover:bg-error/20 focus-visible:ring-error"},
    {2, "Hard", "bg-warning/10 text-warning hover:bg-warning/20 focus-visible:ring-warning"},
    {3, "Good", "bg-success/10 text-success hover:bg-success/20 focus-visible:ring-success"},
    {4, "Easy", "bg-info/10 text-info hover:bg-info/20 focus-visible:ring-info"}
  ]

  @doc """
  The four rating buttons, each labeled with the interval it would give.
  `card_key` identifies the card being rated (see the `StudyKeys` hook).
  """
  attr :intervals, :map, required: true
  attr :card_key, :string, required: true

  attr :suggested, :integer,
    default: nil,
    doc: "a rating to highlight, e.g. from a checked typed answer"

  def rating_buttons(assigns) do
    assigns = assign(assigns, :ratings, @ratings)

    ~H"""
    <div id="rating-buttons" class="grid grid-cols-4 gap-2">
      <button
        :for={{rating, label, colors} <- @ratings}
        type="button"
        id={"rate-#{rating}"}
        phx-click="rate"
        phx-value-rating={rating}
        phx-value-key={@card_key}
        data-suggested={rating == @suggested}
        class={[
          "flex cursor-pointer flex-col items-center rounded-box px-2 py-3 transition active:scale-95",
          "focus-visible:ring-2 focus-visible:outline-none phx-click-loading:opacity-50",
          rating == @suggested && "ring-2 ring-current/40",
          colors
        ]}
      >
        <span class="text-xs font-medium opacity-80">{format_interval(@intervals[rating])}</span>
        <span class="font-semibold">{label}</span>
        <kbd class="mt-1 hidden text-[10px] opacity-60 sm:inline">{rating}</kbd>
      </button>
    </div>
    """
  end

  @doc """
  Remaining card counts: new, learning and review. The kind of the current
  card is underlined.
  """
  attr :counts, :map, required: true
  attr :current, :atom, default: nil

  def queue_counts(assigns) do
    ~H"""
    <div id="queue-counts" class="flex items-center gap-3 text-sm font-semibold tabular-nums">
      <span
        id="count-new"
        title="New"
        class={["text-secondary", @current == :new && "underline underline-offset-4"]}
      >
        {@counts.new}
      </span>
      <span
        id="count-learning"
        title="Learning"
        class={["text-primary", @current == :learning && "underline underline-offset-4"]}
      >
        {@counts.learning}
      </span>
      <span
        id="count-review"
        title="Review"
        class={["text-success", @current == :review && "underline underline-offset-4"]}
      >
        {@counts.review}
      </span>
    </div>
    """
  end

  @doc """
  A flashcard: the prompt and deck header, the front of the card, and
  (when revealed) the answer on the back.
  """
  attr :entry, :map, required: true
  attr :revealed, :boolean, required: true
  attr :settings, :any, required: true

  attr :audio, :map,
    required: true,
    doc: "stored clips by text, from HangukoWeb.AudioHook.urls_for/1"

  attr :remote, :boolean, required: true
  attr :deck_title, :string, default: nil
  attr :typed, :boolean, default: false, doc: "ask for the answer to be typed"
  attr :answer, :map, default: nil, doc: "the checked typed answer, once submitted"
  attr :answer_form, :any, default: nil

  def flashcard(assigns) do
    ~H"""
    <section
      id="flashcard"
      class="mt-5 overflow-hidden rounded-box border border-base-300 bg-base-100 shadow-sm"
    >
      <%!-- The deck gives context, e.g. \"two\" in Sino-Korean vs native numbers --%>
      <p class="px-4 pt-5 text-xs font-semibold tracking-wide text-base-content/40 uppercase sm:px-6">
        <span :if={@deck_title} id="card-deck">{@deck_title} ·</span> {prompt(@entry)}
      </p>

      <.card_front
        entry={@entry}
        revealed={@revealed}
        typed={@typed}
        answer_form={@answer_form}
        audio={@audio}
        remote={@remote}
        settings={@settings}
      />

      <.card_back
        :if={@revealed}
        entry={@entry}
        answer={@answer}
        audio={@audio}
        remote={@remote}
        settings={@settings}
      />
    </section>
    """
  end

  attr :entry, :map, required: true
  attr :revealed, :boolean, required: true
  attr :typed, :boolean, default: false
  attr :answer_form, :any, default: nil
  attr :audio, :map, required: true
  attr :remote, :boolean, required: true
  attr :settings, :any, required: true

  defp card_front(assigns) do
    ~H"""
    <div
      id="card-front"
      class="flex min-h-48 flex-col items-center justify-center px-4 py-8 text-center sm:px-6"
    >
      <%= cond do %>
        <% @entry.template == :cloze -> %>
          <.cloze_sentence item={@entry.item} />
          <p class="mt-4 text-base-content/70">{@entry.item.meaning}</p>
        <% @entry.template == :recall -> %>
          <p class="text-3xl font-semibold text-balance">
            {Enum.join(Item.meanings(@entry.item), ", ")}
          </p>
          <div class="mt-3 flex flex-wrap items-center justify-center gap-2 text-sm text-base-content/50">
            <span :if={@entry.item.part_of_speech}>{@entry.item.part_of_speech}</span>
            <.politeness_badge
              :if={@entry.item.metadata["politeness"]}
              level={@entry.item.metadata["politeness"]}
            />
          </div>
          <%!-- \"Thank you\" alone doesn't say which phrase; the situation does --%>
          <p
            :if={@entry.item.metadata["context"]}
            id="card-context"
            class="mt-3 text-sm text-base-content/60"
          >
            {@entry.item.metadata["context"]}
          </p>
          <.form
            :if={@typed and not @revealed}
            for={@answer_form}
            id="answer-form"
            phx-submit="answer"
            class="mt-6 w-full max-w-sm"
          >
            <input type="hidden" name="answer[key]" value={card_key(@entry)} />
            <.input
              field={@answer_form[:text]}
              id="answer-input"
              type="text"
              lang="ko"
              aria-label="Your answer in Korean"
              placeholder="Type it in Korean"
              autocomplete="off"
              autocapitalize="off"
              spellcheck="false"
              enterkeyhint="done"
              phx-mounted={JS.focus()}
              class="w-full rounded-field border border-base-300 bg-base-100 px-4 py-3 text-center text-2xl transition outline-none placeholder:text-base placeholder:text-base-content/30 focus:border-primary focus:ring-2 focus:ring-primary/20"
            />
          </.form>
        <% true -> %>
          <div class="flex items-center gap-2">
            <.korean class="text-5xl leading-tight font-medium sm:text-6xl">
              {@entry.item.korean}
            </.korean>
            <.speak entry={@entry} audio={@audio} remote={@remote} settings={@settings} />
          </div>
      <% end %>
    </div>
    """
  end

  attr :entry, :map, required: true
  attr :answer, :map, default: nil
  attr :audio, :map, required: true
  attr :remote, :boolean, required: true
  attr :settings, :any, required: true

  defp card_back(assigns) do
    ~H"""
    <div
      id="card-answer"
      class="border-t border-base-300 bg-base-200/40 px-4 py-6 text-center sm:px-6"
    >
      <.answer_result :if={@answer} answer={@answer} />
      <%= cond do %>
        <% @entry.template == :cloze -> %>
          <div class="flex items-center justify-center gap-2">
            <.cloze_sentence item={@entry.item} reveal />
            <.speak entry={@entry} audio={@audio} remote={@remote} settings={@settings} />
          </div>
        <% @entry.template == :recall -> %>
          <div class="flex items-center justify-center gap-2">
            <.korean class="text-4xl leading-tight font-medium sm:text-5xl">
              {@entry.item.korean}
            </.korean>
            <.speak entry={@entry} audio={@audio} remote={@remote} settings={@settings} />
          </div>
          <p
            :if={@settings.show_romanization && @entry.item.romanization}
            class="mt-2 text-secondary"
          >
            {@entry.item.romanization}
          </p>
        <% @entry.item.kind == :jamo -> %>
          <p class="text-3xl font-semibold text-secondary">{@entry.item.romanization}</p>
          <p :if={@entry.item.metadata["name"]} class="mt-2 text-sm text-base-content/60">
            Called
            <.korean class="font-medium text-base-content">{@entry.item.metadata["name"]}</.korean>
          </p>
        <% true -> %>
          <p class="text-2xl font-semibold text-balance">
            {Enum.join(Item.meanings(@entry.item), ", ")}
          </p>
          <div :if={@entry.item.metadata["politeness"]} class="mt-2">
            <.politeness_badge level={@entry.item.metadata["politeness"]} />
          </div>
          <p
            :if={@entry.item.metadata["context"]}
            id="card-context"
            class="mt-2 text-sm text-base-content/60"
          >
            {@entry.item.metadata["context"]}
          </p>
          <p
            :if={@settings.show_romanization && @entry.item.romanization}
            class="mt-2 text-secondary"
          >
            {@entry.item.romanization}
          </p>
      <% end %>

      <div class="mx-auto mt-4 max-w-md space-y-1.5 text-sm text-base-content/70">
        <p :if={@entry.item.metadata["literal"]}>
          Literally: <em>{@entry.item.metadata["literal"]}</em>
        </p>
        <p :if={@entry.item.metadata["example_word"]}>
          As in
          <.korean class="font-medium text-base-content">
            {@entry.item.metadata["example_word"]}
          </.korean>
          ({@entry.item.metadata["example_meaning"]})
        </p>
        <p :if={@entry.item.hint}>{@entry.item.hint}</p>
        <p :if={@entry.item.notes}>{@entry.item.notes}</p>
      </div>
    </div>
    """
  end

  attr :entry, :map, required: true
  attr :audio, :map, required: true
  attr :remote, :boolean, required: true
  attr :settings, :any, required: true

  defp speak(assigns) do
    ~H"""
    <.speak_button
      id="study-speak"
      item={@entry.item}
      audio={@audio}
      remote={@remote}
      rate={@settings.tts_rate}
      size="lg"
      data-primary-speak
    />
    """
  end

  defp prompt(%{template: :cloze}), do: "Which grammar fills the gap?"
  defp prompt(%{template: :recall}), do: "How do you say this in Korean?"
  defp prompt(%{item: %Item{kind: :jamo}}), do: "What sound does this letter make?"
  defp prompt(_entry), do: "What does this mean?"

  @doc """
  The learner's answer, marked up against the right one: extra characters
  struck out, missing ones filled in, wrong ones underlined, and for wrong
  syllables, which letter was off.
  """
  attr :answer, :map, required: true

  def answer_result(assigns) do
    assigns =
      assign(assigns, :letters, for({:sub, _, _, [_ | _]} = sub <- assigns.answer.diff, do: sub))

    ~H"""
    <div id="answer-result" data-verdict={@answer.verdict} class="mb-6">
      <%= if @answer.verdict == :wrong do %>
        <p class="inline-flex items-center gap-1.5 text-sm font-semibold text-error">
          <.icon name="hero-x-circle" class="size-5" /> Not quite
        </p>
        <p id="answer-diff" class="mt-2" aria-label={"You wrote #{@answer.typed}"}>
          <%!-- One element per character, with no whitespace between them,
               which would otherwise show as gaps inside the word --%>
          <.korean class="text-2xl leading-snug font-medium sm:text-3xl">
            <span :for={part <- @answer.diff} class={diff_class(part)}>{diff_text(part)}</span>
          </.korean>
        </p>
        <ul
          :if={@letters != []}
          id="answer-letters"
          class="mx-auto mt-3 max-w-sm space-y-1 text-sm text-base-content/70"
        >
          <li :for={{:sub, typed, expected, jamo} <- @letters}>
            <.korean class="font-medium text-error">{typed}</.korean>
            <.icon name="hero-arrow-right" class="size-3 text-base-content/40" />
            <.korean class="font-medium text-success">{expected}</.korean>: {Enum.map_join(
              jamo,
              "; ",
              &letter_note/1
            )}
          </li>
        </ul>
      <% else %>
        <p class="inline-flex items-center gap-1.5 text-sm font-semibold text-success">
          <.icon name="hero-check-circle" class="size-5" /> Correct
        </p>
        <p :if={@answer.verdict == :spacing} class="mt-1 text-sm text-base-content/60">
          Mind the spacing: you wrote
          <.korean class="font-medium">{@answer.typed}</.korean>
        </p>
      <% end %>
    </div>
    """
  end

  # Extra characters struck out, missing ones filled in, wrong ones underlined.
  defp diff_class({:eq, _char}), do: nil
  defp diff_class({:del, _char}), do: "text-error/70 line-through decoration-2"
  defp diff_class({:ins, _char}), do: "rounded bg-success/15 px-0.5 text-success"

  defp diff_class({:sub, _typed, _expected, _jamo}),
    do: "text-error underline decoration-wavy decoration-2 underline-offset-6"

  # Only a space that is itself the mistake needs to be visible.
  defp diff_text({:eq, char}), do: char
  defp diff_text({:sub, typed, _expected, _jamo}), do: visible_space(typed)
  defp diff_text({_op, char}), do: visible_space(char)

  defp visible_space(" "), do: "␣"
  defp visible_space(char), do: char

  @positions %{initial: "first consonant", medial: "vowel", final: "final consonant"}

  defp letter_note({:final, typed, nil}), do: "no final consonant, not #{typed}"
  defp letter_note({:final, nil, expected}), do: "final consonant #{expected} is missing"

  defp letter_note({position, typed, expected}),
    do: "#{@positions[position]} #{expected}, not #{typed}"

  @doc """
  A sentence with its grammar point highlighted or blanked out.

  When `reveal` is false (the default), the grammar is replaced by a blank line
  for the learner to recall. When `reveal` is true, the grammar is wrapped in a
  `<mark>` tag. If the item has no cloze markup, the Korean text is rendered as-is.
  """
  attr :item, :any, required: true
  attr :reveal, :boolean, default: false
  attr :class, :any, default: nil
  attr :mark_class, :any, default: nil

  def cloze_sentence(assigns) do
    parts = Item.cloze_parts(assigns.item)
    assigns = assign(assigns, :parts, parts)

    ~H"""
    <.korean class={@class || "text-2xl leading-snug font-medium text-balance sm:text-3xl"}>
      <%= case @parts do %>
        <% {before, target, rest} -> %>
          {before}
          <%= if @reveal do %>
            <mark class={["rounded bg-primary/15 text-primary", @mark_class || "px-1"]}>{target}</mark>
          <% else %>
            <span class="mx-1 inline-block w-20 border-b-2 border-primary align-baseline"></span>
          <% end %>
          {rest}
        <% nil -> %>
          {@item.korean}
      <% end %>
    </.korean>
    """
  end

  @doc """
  The end-of-session screen: congratulates the learner, shows today's review
  stats or limit notice, and links back to the dashboard or deck browser.
  """
  attr :session, :map, required: true
  attr :next_learning_due, :any, required: true
  attr :has_decks, :boolean, required: true
  attr :limits, :map, required: true
  attr :settings, :any, required: true

  def session_done(assigns) do
    ~H"""
    <section
      id="session-done"
      class="mt-8 rounded-box border border-base-300 bg-base-100 px-4 py-10 text-center sm:px-6"
    >
      <%= if @has_decks do %>
        <div class="mx-auto flex size-14 items-center justify-center rounded-full bg-success/15 text-success">
          <.icon name="hero-check" class="size-8" />
        </div>
        <h1 class="mt-4 text-2xl font-bold">{done_title(@session, @limits)}</h1>
        <p class="mt-2 text-base-content/70">
          <%= if @next_learning_due do %>
            Some cards you're learning come back later today. Leave this page open and they'll
            appear when they're due.
          <% else %>
            You're done for today. Come back tomorrow for your next reviews.
          <% end %>
        </p>

        <.limit_notice
          id="limit-notice"
          new_limit_reached={@limits.new_limit_reached}
          review_limit_reached={@limits.review_limit_reached}
          settings={@settings}
          class="mx-auto mt-6 max-w-md"
        />

        <dl
          :if={@session.reviewed > 0}
          id="session-stats"
          class="mx-auto mt-6 grid max-w-sm grid-cols-3 gap-2"
        >
          <div class="rounded-box bg-base-200/60 px-3 py-2">
            <dt class="text-xs text-base-content/60">Cards</dt>
            <dd class="text-xl font-semibold">{@session.reviewed}</dd>
          </div>
          <div class="rounded-box bg-base-200/60 px-3 py-2">
            <dt class="text-xs text-base-content/60">Remembered</dt>
            <dd class="text-xl font-semibold">{remembered_percent(@session)}%</dd>
          </div>
          <div class="rounded-box bg-base-200/60 px-3 py-2">
            <dt class="text-xs text-base-content/60">Minutes</dt>
            <dd class="text-xl font-semibold">{max(round(@session.duration_ms / 60_000), 1)}</dd>
          </div>
        </dl>

        <.link
          navigate={~p"/dashboard"}
          class="mt-8 inline-flex items-center gap-2 rounded-field bg-primary px-5 py-2.5 font-semibold text-primary-content transition hover:brightness-110"
        >
          Back to dashboard
        </.link>
      <% else %>
        <h1 class="text-2xl font-bold">Pick something to study</h1>
        <p class="mt-2 text-base-content/70">
          You aren't studying any decks yet. Add a deck and its cards will show up here.
        </p>
        <.link
          navigate={~p"/decks"}
          class="mt-6 inline-flex items-center gap-2 rounded-field bg-primary px-5 py-2.5 font-semibold text-primary-content transition hover:brightness-110"
        >
          Browse decks
        </.link>
      <% end %>
    </section>
    """
  end

  defp done_title(%{reviewed: reviewed}, _limits) when reviewed > 0, do: "Nice work!"
  defp done_title(_session, %{new_limit_reached: true}), do: "Daily limit reached"
  defp done_title(_session, %{review_limit_reached: true}), do: "Daily limit reached"
  defp done_title(_session, _limits), do: "Nothing to study right now"

  defp remembered_percent(%{reviewed: reviewed, ratings: ratings}) do
    round((reviewed - ratings[1]) / reviewed * 100)
  end

  @doc """
  A control to mark comprehension material — a reading or a dialogue — as
  complete, or to remove the completion once it is marked.

  The button shows "Mark complete" when `completed` is false and "Completed"
  when true. It sends the event `HangukoWeb.ComprehensionMaterial` names for
  `kind` (`mark_<kind>_complete` / `unmark_<kind>_complete`); the LiveView
  handles them, and anonymous visitors using the control are redirected to
  log in by the LiveView.
  """
  attr :id, :string, required: true
  attr :kind, :string, required: true, values: ~w(reading dialogue), doc: "what is completed"
  attr :completed, :boolean, required: true, doc: "whether the material is already completed"
  attr :class, :string, default: nil

  def complete_control(assigns) do
    ~H"""
    <div id={@id} class={[@class, "mt-2"]}>
      <button
        type="button"
        id={if(@completed, do: "unmark-#{@kind}-complete", else: "mark-#{@kind}-complete")}
        phx-click={
          if(@completed,
            do: ComprehensionMaterial.unmark_event(@kind),
            else: ComprehensionMaterial.mark_event(@kind)
          )
        }
        class={[
          "inline-flex items-center gap-2 rounded-field px-3 py-1.5 text-sm font-semibold text-success transition",
          if(@completed,
            do: "bg-success/10 hover:bg-success/20",
            else: "border border-success bg-success/5 hover:bg-success/10"
          )
        ]}
      >
        <.icon name="hero-check-circle" class="size-4" />
        {if(@completed, do: "Completed", else: "Mark complete")}
      </button>
    </div>
    """
  end

  @doc """
  A small checkmark badge shown next to completed comprehension material.

  Renders only when `completed` is true.
  """
  attr :kind, :string, required: true, values: ~w(reading dialogue), doc: "what was completed"
  attr :item, :map, required: true, doc: "the reading or dialogue that may be completed"
  attr :completed, :boolean, required: true, doc: "whether the material is completed"
  attr :class, :string, default: nil

  def complete_badge(assigns) do
    ~H"""
    <span
      :if={@completed}
      id={"#{@kind}-complete-badge-#{@item.id}"}
      class={@class}
      aria-label="Completed"
    >
      <.icon name="hero-check-circle" class="size-4 text-success" />
    </span>
    """
  end

  @doc """
  The panel shown in place of comprehension material that is locked: why it
  is locked, and the dependencies that still need learning before it
  unlocks. The reading and dialogue show pages render this instead of the
  material itself while any of its dependencies is outside the learner's
  Learned State (the rule is `Hanguko.Progress`'s).

  `kind` is `"reading"` or `"dialogue"`: it names the panel's DOM ids with
  the material's kind — the section is `<kind>-locked`, the dependency list
  `<kind>-dependencies`, its rows `<kind>-dependency-item-<id>` and
  `<kind>-dependency-grammar-<id>` — and the heading with it too. `unmet`
  maps to the material's unmet dependencies, as
  `Hanguko.Progress.unmet_reading_dependencies/2` and friends return them:
  `%{items: [%Item{}], grammar_points: [%GrammarPoint{}]}`.
  """
  attr :kind, :string, required: true, values: ~w(reading dialogue)
  attr :unmet, :map, required: true

  def locked_panel(assigns) do
    ~H"""
    <section
      id={"#{@kind}-locked"}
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
          <h2 class="font-semibold">This {@kind} is locked</h2>
          <p class="text-sm text-base-content/60">
            Learn the words and grammar it uses and it unlocks on its own.
          </p>
        </div>
      </div>

      <div id={"#{@kind}-dependencies"} class="mt-5">
        <h3 class="text-xs font-semibold tracking-wide text-base-content/50 uppercase">
          What you need first
        </h3>
        <ul class="mt-2 space-y-1.5">
          <li
            :for={item <- @unmet.items}
            id={"#{@kind}-dependency-item-#{item.id}"}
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
            id={"#{@kind}-dependency-grammar-#{point.id}"}
            class="flex items-baseline gap-2 text-sm"
          >
            <.icon name="hero-academic-cap" class="size-4 shrink-0 text-base-content/40" />
            <span class="font-medium">{point.title}</span>
            <span class="text-base-content/60">{point.pattern}</span>
          </li>
        </ul>
      </div>
    </section>
    """
  end
end
