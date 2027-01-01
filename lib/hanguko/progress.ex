defmodule Hanguko.Progress do
  @moduledoc """
  A learner's progress over time: study streaks, daily activity, recent
  totals, retention, the reviews coming due, where their cards stand, which
  readings and dialogues they have completed, and which of them they are
  allowed to study.

  The analytics are computed from rows the study loop already writes — mostly
  `review_logs`, which keeps every review along with the card's state before
  and after it — rather than stored separately. Completions are stored in
  `reading_completions` and `dialogue_completions`, one row per learner and
  piece of comprehension material. They record when the material was finished
  and do not affect SRS scheduling or the study queue; completed material
  remains readable.

  A reading or dialogue is **locked** until every dependency it declares —
  vocabulary items and grammar points, in the curriculum's junction tables —
  is in the learner's **Learned State** (see GLOSSARY.md): a card of the item
  in `review` or `relearning` state, and a `grammar_progress` row for the
  grammar point. `unmet_reading_dependencies/2` and
  `unmet_dialogue_dependencies/2` evaluate that per learner, and
  `ready_to_read/1` and `ready_to_read_dialogues/1` list what is unlocked and
  not yet completed. Material with no dependencies is always unlocked.

  Days are **study days**: in the learner's time zone, turning over at their
  rollover hour (see `Hanguko.SRS.Day`). A review at 1am counts for the day
  before, just as it does for the daily limits.

  The queries themselves are in `Hanguko.Progress.Queries`.
  """
  alias Hanguko.Accounts.Scope
  alias Hanguko.Content.{Dialogue, Reading}
  alias Hanguko.Progress.{DialogueCompletion, Queries, ReadingCompletion}
  alias Hanguko.Repo
  alias Hanguko.SRS
  alias Hanguko.SRS.{Day, Settings}
  alias Hanguko.SRS.Queries, as: SRSQueries

  @activity_weeks 26
  @recent_days 30
  @forecast_days 30
  # FSRS stability is the number of days until the chance of recalling a card
  # falls to 90%. Three weeks is the usual line between young and mature.
  @mature_stability_days 21

  @doc "How many weeks of daily activity `overview/2` returns."
  def activity_weeks, do: @activity_weeks

  @doc "How many study days, ending today, the recent totals and retention cover."
  def recent_days, do: @recent_days

  @doc "How many study days, starting today, the forecast covers."
  def forecast_days, do: @forecast_days

  @doc "The stability, in days, from which a review card counts as mature."
  def mature_stability_days, do: @mature_stability_days

  @doc """
  The scope's progress as of `now`.

  Returns a map with:

    * `:today` - the current study day
    * `:streak` - `%{current: days, longest: days, studied_today: boolean}`.
      A streak stays current through the day after the last study day, so
      it isn't lost before the learner has had a chance to study today
    * `:activity` - `%{date: date, reviews: count}` for every study day of
      the last `activity_weeks/0` weeks, starting on a Monday
    * `:recent` - `%{reviews: count, duration_ms: total, days_studied: count}`
      over the last `recent_days/0` study days
    * `:retention` - `%{reviews: count, remembered: count, rate: float | nil}`
      over the same days. Only reviews of cards already in review count
      (see `retention/3`); `rate` is `nil` when there are none
    * `:forecast` - `%{date: date, cards: count}` for each of the next
      `forecast_days/0` study days, starting today. Overdue cards count
      towards today
    * `:cards` - counts of the learner's cards by where they stand:
      `:learning`, `:relearning`, `:young`, `:mature` and `:suspended`
      (suspended cards are counted only there), plus `:total`

  ## Options

    * `:settings` - the user's settings, if already loaded
  """
  def overview(%Scope{user: user} = scope, %DateTime{} = now, opts \\ []) do
    settings = opts[:settings] || SRS.get_settings(scope)
    day = {Settings.timezone(settings), settings.day_rollover_hour}
    today = study_date(now, day)
    days = review_days(user.id, day)

    %{
      today: today,
      streak: streak(Map.keys(days), today),
      activity: activity(days, today),
      recent: recent(days, today),
      retention: retention(user.id, day, today),
      forecast: forecast(user.id, day, today),
      cards: card_counts(user.id)
    }
  end

  defp study_date(now, {timezone, hour}) do
    {day_start, _day_end} = Day.bounds(now, timezone, hour)
    day_start |> DateTime.shift_zone!(timezone) |> DateTime.to_date()
  end

  # %{date => %{reviews: count, duration_ms: total}} for every day with reviews.
  defp review_days(user_id, day) do
    user_id
    |> Queries.reviews_by_study_day(day)
    |> Repo.all()
    |> Map.new(&{&1.date, &1})
  end

  defp streak(dates, today) do
    {last, run, longest} =
      dates
      |> Enum.reject(&Date.after?(&1, today))
      |> Enum.sort(Date)
      |> Enum.reduce({nil, 0, 0}, fn date, {previous, run, longest} ->
        run = if previous && Date.diff(date, previous) == 1, do: run + 1, else: 1
        {date, run, max(longest, run)}
      end)

    current = if last && Date.diff(today, last) <= 1, do: run, else: 0
    %{current: current, longest: longest, studied_today: last == today}
  end

  defp activity(days, today) do
    first = today |> Date.add(-7 * (@activity_weeks - 1)) |> Date.beginning_of_week()

    for date <- Date.range(first, today) do
      %{date: date, reviews: get_in(days, [date, :reviews]) || 0}
    end
  end

  defp recent(days, today) do
    first = Date.add(today, 1 - @recent_days)

    in_window =
      for {date, day} <- days,
          not Date.before?(date, first) and not Date.after?(date, today),
          do: day

    %{
      reviews: Enum.sum_by(in_window, & &1.reviews),
      duration_ms: Enum.sum_by(in_window, & &1.duration_ms),
      days_studied: length(in_window)
    }
  end

  # True retention: of the reviews of cards that were already in review, the
  # share not rated Again. Learning steps are left out, because missing a
  # card first seen ten minutes ago says little about long-term memory.
  defp retention(user_id, day, today) do
    first = Date.add(today, 1 - @recent_days)
    {reviews, remembered} = user_id |> Queries.retention_since(day, first) |> Repo.one()

    %{reviews: reviews, remembered: remembered, rate: if(reviews > 0, do: remembered / reviews)}
  end

  # Counts what the queue would show: the same decks, and the same cards, so
  # it never promises cards a session wouldn't offer. It counts cards due, not
  # what a session will allow, so the daily review limit and sibling burying
  # can still push some of them to a later day.
  defp forecast(user_id, day, today) do
    last = Date.add(today, @forecast_days - 1)
    deck_ids = user_id |> SRSQueries.studied_deck_ids() |> Repo.all()

    due =
      user_id
      |> Queries.due_by_study_day(deck_ids, day, today, last)
      |> Repo.all()
      |> Map.new(&{&1.date, &1.cards})

    for date <- Date.range(today, last), do: %{date: date, cards: Map.get(due, date, 0)}
  end

  # Every card the learner has, whether or not its deck is still enrolled,
  # except those of retired content.
  defp card_counts(user_id) do
    user_id |> Queries.card_counts(@mature_stability_days) |> Repo.one()
  end

  ## Reading Completions

  @doc """
  Marks a reading as completed for the scope's user at `now`.

  `reading` is a `%Hanguko.Content.Reading{}` or its id. `now` is when the
  reading was completed and defaults to the current time.

  Returns `{:ok, reading_completion}` on success, `{:error, changeset}` on
  validation or database errors, or `{:error, :unauthenticated}` for a `nil`
  scope.
  """
  def mark_reading_complete(scope, reading, now \\ DateTime.utc_now(:second))

  def mark_reading_complete(nil, _reading, _now), do: {:error, :unauthenticated}

  def mark_reading_complete(%Scope{user: user}, reading, now) do
    %ReadingCompletion{user_id: user.id, reading_id: reading_id(reading)}
    |> ReadingCompletion.changeset(%{completed_at: now})
    |> Repo.insert()
  end

  @doc """
  Returns the reading completion record for the scope's user and `reading`,
  or `nil` if not completed or the scope is `nil`.

  `reading` is a `%Hanguko.Content.Reading{}` or its id.
  """
  def get_reading_completion(nil, _reading), do: nil

  def get_reading_completion(%Scope{user: user}, reading) do
    user.id
    |> Queries.reading_completion(reading_id(reading))
    |> Repo.one()
  end

  @doc """
  Returns `true` if the scope's user has completed `reading`, or `false` for
  an anonymous visitor or an uncompleted reading.

  `reading` is a `%Hanguko.Content.Reading{}` or its id.
  """
  def reading_completed?(nil, _reading), do: false

  def reading_completed?(%Scope{user: user}, reading) do
    user.id
    |> Queries.reading_completion(reading_id(reading))
    |> Repo.exists?()
  end

  @doc """
  Returns a list of reading IDs that the scope's user has completed. Anonymous
  visitors have completed nothing.
  """
  def list_completed_reading_ids(nil), do: []

  def list_completed_reading_ids(%Scope{user: user}) do
    user.id
    |> Queries.completed_reading_ids()
    |> Repo.all()
  end

  @doc """
  Removes a reading completion record for `reading`, which is a
  `%Hanguko.Content.Reading{}` or its id.

  Returns `{:ok, count}` where `count` is the number of deleted rows (0 or 1),
  or `{:error, :unauthenticated}` for a `nil` scope.
  """
  def unmark_reading_complete(nil, _reading), do: {:error, :unauthenticated}

  def unmark_reading_complete(%Scope{user: user}, reading) do
    {count, _} = Repo.delete_all(Queries.reading_completion(user.id, reading_id(reading)))
    {:ok, count}
  end

  defp reading_id(%Reading{id: reading_id}), do: reading_id
  defp reading_id(reading_id) when is_integer(reading_id), do: reading_id

  ## Reading unlocks

  @doc """
  For each of `readings`, the dependencies that are not yet in the scope's
  user's **Learned State**: a map of reading id to
  `%{unmet?: boolean, items: [%Item{}], grammar_points: [%GrammarPoint{}]}`.

  `unmet?` is true when at least one dependency is missing; the two lists
  name what is missing. A reading whose dependencies are all met — or that
  declares none — has `unmet?: false` and two empty lists.

  A vocabulary dependency is met when the user owns a card for the item in
  `review` or `relearning` state; a grammar dependency is met when a
  `grammar_progress` row exists for the point.

  An anonymous visitor has learned nothing, so every dependency of theirs is
  unmet and only dependency-free readings are unlocked for them.
  """
  def unmet_reading_dependencies(scope, readings) do
    user_id = user_id(scope)
    reading_ids = Enum.map(readings, & &1.id)

    items_by_reading =
      user_id
      |> Queries.unmet_item_dependencies(reading_ids)
      |> Repo.all()
      |> Enum.group_by(fn {reading_id, _item} -> reading_id end, fn {_reading_id, item} ->
        item
      end)

    grammar_by_reading =
      user_id
      |> Queries.unmet_grammar_dependencies(reading_ids)
      |> Repo.all()
      |> Enum.group_by(fn {reading_id, _point} -> reading_id end, fn {_reading_id, point} ->
        point
      end)

    Map.new(readings, fn reading ->
      items = Map.get(items_by_reading, reading.id, [])
      grammar_points = Map.get(grammar_by_reading, reading.id, [])

      {reading.id,
       %{
         unmet?: items != [] or grammar_points != [],
         items: items,
         grammar_points: grammar_points
       }}
    end)
  end

  defp user_id(%Scope{user: user}), do: user.id
  defp user_id(nil), do: nil

  @doc """
  The readings the scope's user is ready to read: unlocked — every declared
  dependency is in their **Learned State** — and not yet completed. In
  curriculum order, deck by deck, then by the reading's position, with each
  reading's deck preloaded.

  Completed readings are left out: they stay readable from wherever the
  learner finished them, but they are no longer *newly* available to read.
  An anonymous visitor has learned nothing, so only dependency-free readings
  are offered to them.
  """
  def ready_to_read(scope) do
    scope
    |> user_id()
    |> Queries.ready_to_read()
    |> Repo.all()
  end

  ## Dialogue Completions

  @doc """
  Marks a dialogue as completed for the scope's user at `now`.

  `dialogue` is a `%Hanguko.Content.Dialogue{}` or its id. `now` is when the
  dialogue was completed and defaults to the current time.

  Returns `{:ok, dialogue_completion}` on success, `{:error, changeset}` on
  validation or database errors, or `{:error, :unauthenticated}` for a `nil`
  scope.
  """
  def mark_dialogue_complete(scope, dialogue, now \\ DateTime.utc_now(:second))

  def mark_dialogue_complete(nil, _dialogue, _now), do: {:error, :unauthenticated}

  def mark_dialogue_complete(%Scope{user: user}, dialogue, now) do
    %DialogueCompletion{user_id: user.id, dialogue_id: dialogue_id(dialogue)}
    |> DialogueCompletion.changeset(%{completed_at: now})
    |> Repo.insert()
  end

  @doc """
  Returns the dialogue completion record for the scope's user and `dialogue`,
  or `nil` if not completed or the scope is `nil`.

  `dialogue` is a `%Hanguko.Content.Dialogue{}` or its id.
  """
  def get_dialogue_completion(nil, _dialogue), do: nil

  def get_dialogue_completion(%Scope{user: user}, dialogue) do
    user.id
    |> Queries.dialogue_completion(dialogue_id(dialogue))
    |> Repo.one()
  end

  @doc """
  Returns `true` if the scope's user has completed `dialogue`, or `false` for
  an anonymous visitor or an uncompleted dialogue.

  `dialogue` is a `%Hanguko.Content.Dialogue{}` or its id.
  """
  def dialogue_completed?(nil, _dialogue), do: false

  def dialogue_completed?(%Scope{user: user}, dialogue) do
    user.id
    |> Queries.dialogue_completion(dialogue_id(dialogue))
    |> Repo.exists?()
  end

  @doc """
  Returns a list of dialogue IDs that the scope's user has completed.
  Anonymous visitors have completed nothing.
  """
  def list_completed_dialogue_ids(nil), do: []

  def list_completed_dialogue_ids(%Scope{user: user}) do
    user.id
    |> Queries.completed_dialogue_ids()
    |> Repo.all()
  end

  @doc """
  Removes a dialogue completion record for `dialogue`, which is a
  `%Hanguko.Content.Dialogue{}` or its id.

  Returns `{:ok, count}` where `count` is the number of deleted rows (0 or 1),
  or `{:error, :unauthenticated}` for a `nil` scope.
  """
  def unmark_dialogue_complete(nil, _dialogue), do: {:error, :unauthenticated}

  def unmark_dialogue_complete(%Scope{user: user}, dialogue) do
    {count, _} = Repo.delete_all(Queries.dialogue_completion(user.id, dialogue_id(dialogue)))
    {:ok, count}
  end

  defp dialogue_id(%Dialogue{id: dialogue_id}), do: dialogue_id
  defp dialogue_id(dialogue_id) when is_integer(dialogue_id), do: dialogue_id

  ## Dialogue unlocks

  @doc """
  For each of `dialogues`, the dependencies that are not yet in the scope's
  user's **Learned State**: a map of dialogue id to
  `%{unmet?: boolean, items: [%Item{}], grammar_points: [%GrammarPoint{}]}`.

  `unmet?` is true when at least one dependency is missing; the two lists
  name what is missing. A dialogue whose dependencies are all met — or that
  declares none — has `unmet?: false` and two empty lists.

  A vocabulary dependency is met when the user owns a card for the item in
  `review` or `relearning` state; a grammar dependency is met when a
  `grammar_progress` row exists for the point.

  An anonymous visitor has learned nothing, so every dependency of theirs is
  unmet and only dependency-free dialogues are unlocked for them.
  """
  def unmet_dialogue_dependencies(scope, dialogues) do
    user_id = user_id(scope)
    dialogue_ids = Enum.map(dialogues, & &1.id)

    items_by_dialogue =
      user_id
      |> Queries.unmet_dialogue_item_dependencies(dialogue_ids)
      |> Repo.all()
      |> Enum.group_by(fn {dialogue_id, _item} -> dialogue_id end, fn {_dialogue_id, item} ->
        item
      end)

    grammar_by_dialogue =
      user_id
      |> Queries.unmet_dialogue_grammar_dependencies(dialogue_ids)
      |> Repo.all()
      |> Enum.group_by(fn {dialogue_id, _point} -> dialogue_id end, fn {_dialogue_id, point} ->
        point
      end)

    Map.new(dialogues, fn dialogue ->
      items = Map.get(items_by_dialogue, dialogue.id, [])
      grammar_points = Map.get(grammar_by_dialogue, dialogue.id, [])

      {dialogue.id,
       %{
         unmet?: items != [] or grammar_points != [],
         items: items,
         grammar_points: grammar_points
       }}
    end)
  end

  @doc """
  The dialogues the scope's user is ready to read: unlocked — every declared
  dependency is in their **Learned State** — and not yet completed. In
  curriculum order, deck by deck, then by the dialogue's position, with each
  dialogue's deck preloaded.

  Completed dialogues are left out: they stay readable from wherever the
  learner finished them, but they are no longer *newly* available to read.
  An anonymous visitor has learned nothing, so only dependency-free dialogues
  are offered to them.
  """
  def ready_to_read_dialogues(scope) do
    scope
    |> user_id()
    |> Queries.ready_to_read_dialogues()
    |> Repo.all()
  end
end
