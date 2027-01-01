defmodule Hanguko.Content do
  @moduledoc """
  The global curriculum: decks, their items, grammar points, readings,
  dialogues, and the dependencies they declare. Content is read-only at
  runtime; it is maintained as YAML packs in `priv/content` and loaded with
  `mix hanguko.content.import`.

  Queries are built in `Hanguko.Content.Queries`.
  """
  alias Hanguko.Accounts.Scope
  alias Hanguko.Repo
  alias Hanguko.Content.{GrammarPoint, GrammarProgress, Item, Queries}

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
  Lists active readings belonging to the deck with `deck_id`, in position order.
  """
  def list_readings_for_deck(deck_id) do
    Queries.active_readings()
    |> Queries.readings_for_deck(deck_id)
    |> Repo.all()
  end

  @doc """
  Gets an active reading by slug, with its deck preloaded.

  Raises `Ecto.NoResultsError` if the reading does not exist.
  """
  def get_reading_by_slug!(slug) do
    Queries.active_readings()
    |> Queries.reading_by_slug(slug)
    |> Queries.with_deck()
    |> Repo.one!()
  end

  ## Dialogues

  @doc """
  Lists active dialogues belonging to the deck with `deck_id`, in position
  order.
  """
  def list_dialogues_for_deck(deck_id) do
    Queries.active_dialogues()
    |> Queries.dialogues_for_deck(deck_id)
    |> Repo.all()
  end

  @doc """
  Gets an active dialogue by slug, with its deck preloaded.

  Raises `Ecto.NoResultsError` if the dialogue does not exist.
  """
  def get_dialogue_by_slug!(slug) do
    Queries.active_dialogues()
    |> Queries.dialogue_by_slug(slug)
    |> Queries.with_deck()
    |> Repo.one!()
  end

  @doc """
  Returns the speech entries of every active dialogue line, as
  `{text, opts}` pairs for `Hanguko.Audio.Batch`: each line's Korean text with
  its speaker's `:voice` from the dialogue's Voice Mapping, so
  `mix hanguko.audio.generate` pre-renders every line in the voice its speaker
  speaks with.

  A line whose speaker declares no voice — which the changeset does not allow,
  but stored rows can — falls back to the configured default voice by carrying
  no `:voice` option.
  """
  def dialogue_speech_entries do
    for dialogue <- Queries.active_dialogues() |> Repo.all(),
        line <- dialogue.lines,
        korean when is_binary(korean) <- [line["korean"]],
        do: {korean, line_opts(dialogue.speakers, line["speaker"])}
  end

  defp line_opts(speakers, speaker) do
    case get_in(speakers, [speaker, "voice"]) do
      voice when is_binary(voice) and voice != "" -> [voice: voice]
      _other -> []
    end
  end
end
