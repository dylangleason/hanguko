defmodule Hanguko.Content do
  @moduledoc """
  The global curriculum: decks and their items. Content is read-only at
  runtime; it is maintained as YAML packs in `priv/content` and loaded with
  `mix hanguko.content.import`.

  Queries are built in `Hanguko.Content.Queries`.
  """
  alias Hanguko.Accounts.Scope
  alias Hanguko.Repo
  alias Hanguko.Content.{Deck, GrammarPoint, GrammarProgress, Item, Queries}

  @doc """
  Lists active decks with `item_count` populated, in curriculum order: by
  kind (in the order of `Deck.kinds/0`), then level and position.

  ## Options

    * `:kind` - only return decks of this kind, or of any kind in this list
  """
  def list_decks(opts \\ []) do
    Queries.active_decks_with_item_counts()
    |> Queries.of_kind(opts[:kind])
    |> Queries.in_curriculum_order()
    |> Repo.all()
  end

  @doc """
  Gets an active deck by id, with `item_count` populated.

  Raises `Ecto.NoResultsError` if the deck does not exist.
  """
  def get_deck!(id) do
    Queries.active_decks_with_item_counts() |> Queries.deck_by_id(id) |> Repo.one!()
  end

  @doc """
  Lists active decks of `kind` with their active items preloaded in order.
  """
  def list_decks_with_items(kind) do
    Queries.active_decks()
    |> Queries.of_kind(kind)
    |> Queries.in_curriculum_order()
    |> Queries.with_active_items()
    |> Repo.all()
  end

  @doc """
  Gets an active deck by slug with its active items preloaded in order.

  Raises `Ecto.NoResultsError` if the deck does not exist.
  """
  def get_deck_by_slug!(slug) do
    Queries.active_decks()
    |> Queries.deck_by_slug(slug)
    |> Queries.with_active_items()
    |> Repo.one!()
  end

  @doc "Gets an active deck by slug, without its items. Returns `nil` if not found."
  def get_deck_by_slug(slug) when is_binary(slug) do
    Queries.active_decks() |> Queries.deck_by_slug(slug) |> Repo.one()
  end

  ## Grammar

  @doc """
  Lists active grammar points in curriculum order, each with `learned_at`
  set for the scope's user (`nil` for anonymous visitors).
  """
  def list_grammar_points(scope \\ nil) do
    scope
    |> user_id()
    |> Queries.active_grammar_points()
    |> Queries.in_lesson_order()
    |> Repo.all()
  end

  @doc """
  Gets an active grammar point by slug, with `learned_at` for the scope's
  user, its deck, and its active example sentences preloaded in order.

  Raises `Ecto.NoResultsError` if the point does not exist.
  """
  def get_grammar_point_by_slug!(scope, slug) do
    scope
    |> user_id()
    |> Queries.active_grammar_points()
    |> Queries.grammar_point_by_slug(slug)
    |> Queries.with_deck_and_examples()
    |> Repo.one!()
  end

  defp user_id(%Scope{user: user}), do: user.id
  defp user_id(nil), do: nil

  @doc """
  Returns the set of grammar point ids the scope's user has learned.
  Anonymous visitors have learned nothing.
  """
  def learned_grammar_point_ids(nil), do: MapSet.new()

  def learned_grammar_point_ids(%Scope{user: user}) do
    user.id |> Queries.learned_grammar_point_ids() |> Repo.all() |> MapSet.new()
  end

  @doc """
  Marks `point` as learned, which unlocks its example sentences as cloze
  cards. Marking it twice keeps the original `learned_at`.
  """
  def mark_grammar_learned(%Scope{user: user}, %GrammarPoint{id: point_id}, now \\ nil) do
    Repo.insert(
      %GrammarProgress{
        user_id: user.id,
        grammar_point_id: point_id,
        learned_at: now || DateTime.utc_now(:second)
      },
      on_conflict: :nothing,
      conflict_target: [:user_id, :grammar_point_id]
    )
  end

  @doc """
  Returns the distinct texts every active item is pronounced with, in no
  particular order, for `mix hanguko.audio.generate` to pre-render.

  This is `Hanguko.Content.Item.speech_text/1` over the live curriculum, which
  is not always `item.korean`: a jamo item is spoken as its example syllable.
  Pages must speak the same function's output, or they will key to a clip that
  was never generated.

  Distinct, because one phrase can appear as both a deck item and a grammar
  example, and a clip is shared by every text that canonicalizes to it.
  """
  def speech_texts do
    Queries.active_items()
    |> Repo.all()
    |> Enum.map(&Item.speech_text/1)
    |> Enum.uniq()
  end

  @doc """
  Undoes `mark_grammar_learned/3`. The point's sentences leave the study
  queue; cards already introduced keep their history and come back where
  they left off if the point is marked as learned again.
  """
  def unmark_grammar_learned(%Scope{user: user}, %GrammarPoint{id: point_id}) do
    {count, _} = Repo.delete_all(Queries.grammar_progress(user.id, point_id))
    {:ok, count}
  end

  ## Readings

  @doc """
  Lists active readings in curriculum order.

  ## Options

    * `:deck_id` - only return readings belonging to this deck
  """
  def list_readings(opts \\ []) do
    Queries.active_readings()
    |> maybe_filter_deck(opts[:deck_id])
    |> Queries.in_reading_order()
    |> Repo.all()
  end

  defp maybe_filter_deck(query, nil), do: query
  defp maybe_filter_deck(query, deck_id), do: Queries.for_deck(query, deck_id)

  @doc """
  Lists readings for `deck`. Includes active readings, plus any retired
  readings that `scope` has completed so they remain viewable on demand.
  """
  def list_readings_for_deck(deck, scope \\ nil)

  def list_readings_for_deck(%Deck{id: deck_id}, scope),
    do: list_readings_for_deck(deck_id, scope)

  def list_readings_for_deck(deck_id, scope) when is_integer(deck_id) do
    active = list_readings(deck_id: deck_id)

    retired_completed =
      case scope do
        %Hanguko.Accounts.Scope{} ->
          Queries.all_readings()
          |> Queries.for_deck(deck_id)
          |> Queries.in_reading_order()
          |> Repo.all()
          |> Enum.filter(&(&1.retired and Hanguko.Progress.reading_completed?(scope, &1)))

        _ ->
          []
      end

    (active ++ retired_completed)
    |> Enum.sort_by(&{&1.level, &1.position, &1.id})
  end

  @doc """
  Gets a reading by slug with its deck preloaded. Active readings are
  returned for anyone; a retired reading is returned only if `scope`
  has completed it.

  Raises `Ecto.NoResultsError` if the reading does not exist or is retired
  and not completed by the user.
  """
  def get_reading_by_slug!(slug, scope \\ nil) do
    reading =
      Queries.all_readings()
      |> Queries.reading_by_slug(slug)
      |> Queries.with_deck()
      |> Repo.one!()

    if reading.retired and not Hanguko.Progress.reading_completed?(scope, reading) do
      raise Ecto.NoResultsError, queryable: Queries.active_readings()
    else
      reading
    end
  end

  @doc """
  Gets an active reading by slug with its deck preloaded. Returns `nil` if not found.
  """
  def get_reading_by_slug(slug) when is_binary(slug) do
    Queries.active_readings()
    |> Queries.reading_by_slug(slug)
    |> Queries.with_deck()
    |> Repo.one()
  end
end
