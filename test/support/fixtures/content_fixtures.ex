defmodule Hanguko.ContentFixtures do
  @moduledoc """
  Test helpers for creating decks, items, readings, reading dependencies,
  reading completions, dialogues, dialogue dependencies, and dialogue
  completions directly, without YAML packs.
  """

  alias Hanguko.Repo
  alias Hanguko.Content.{Deck, Dialogue, GrammarPoint, Item, Reading}
  alias Hanguko.Content.{DialogueGrammarDependency, DialogueItemDependency}
  alias Hanguko.Content.{ReadingGrammarDependency, ReadingItemDependency}
  alias Hanguko.Progress.{DialogueCompletion, ReadingCompletion}

  def deck_fixture(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    %Deck{}
    |> Deck.import_changeset(
      Enum.into(attrs, %{
        slug: "deck-#{n}",
        title: "Deck #{n}",
        kind: :vocab,
        level: 1,
        position: n
      })
    )
    |> Repo.insert!()
  end

  def grammar_point_fixture(attrs \\ %{}) do
    n = System.unique_integer([:positive])

    %GrammarPoint{}
    |> GrammarPoint.import_changeset(
      Enum.into(attrs, %{
        slug: "point-#{n}",
        title: "-고 싶다",
        pattern: "동사 어간 + 고 싶어요",
        explanation: "Attach **-고 싶어요** to a verb stem.",
        level: 1,
        position: n
      })
    )
    |> Repo.insert!()
  end

  @doc """
  An example sentence for `point`: a sentence item in `deck` whose cloze is
  the grammar being taught.
  """
  def example_fixture(%Deck{} = deck, %GrammarPoint{} = point, attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        korean: "한국에 가고 싶어요.",
        meaning: "I want to go to Korea.",
        kind: :sentence,
        cloze: "고 싶어요"
      })

    # A point belongs to the deck its examples live in, as the importer sets it.
    point |> Ecto.Changeset.change(deck_id: point.deck_id || deck.id) |> Repo.update!()

    deck
    |> item_fixture(attrs)
    |> Ecto.Changeset.change(grammar_point_id: point.id)
    |> Repo.update!()
  end

  def item_fixture(%Deck{} = deck, attrs \\ %{}) do
    n = System.unique_integer([:positive])
    attrs = Enum.into(attrs, %{korean: "사과", meaning: "apple", kind: :word, position: n})

    %Item{deck_id: deck.id}
    |> Item.import_changeset(Map.put_new(attrs, :source_key, "#{deck.slug}/#{n}"))
    |> Repo.insert!()
  end

  def reading_fixture(%Deck{} = deck, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    attrs =
      Enum.into(attrs, %{
        slug: "reading-#{n}",
        title: "Reading #{n}",
        title_ko: "독서 #{n}",
        level: 1,
        position: n,
        paragraphs: [
          %{"korean" => "안녕하세요.", "translation" => "Hello."},
          %{"korean" => "반갑습니다.", "translation" => "Nice to meet you."}
        ]
      })

    %Reading{deck_id: deck.id}
    |> Reading.import_changeset(attrs)
    |> Repo.insert!()
  end

  @doc """
  Declares `item` as a vocabulary dependency of `reading`, the way the
  importer would after resolving a pack's `dependencies: items:`.
  """
  def reading_item_dependency_fixture(%Reading{} = reading, %Item{} = item) do
    %ReadingItemDependency{reading_id: reading.id, item_id: item.id}
    |> Repo.insert!()
  end

  @doc """
  Declares `point` as a grammar dependency of `reading`, the way the
  importer would after resolving a pack's `dependencies: grammar_points:`.
  """
  def reading_grammar_dependency_fixture(%Reading{} = reading, %GrammarPoint{} = point) do
    %ReadingGrammarDependency{reading_id: reading.id, grammar_point_id: point.id}
    |> Repo.insert!()
  end

  def reading_completion_fixture(
        %Hanguko.Accounts.User{} = user,
        %Reading{} = reading,
        attrs \\ %{}
      ) do
    attrs = Enum.into(attrs, %{completed_at: DateTime.utc_now(:second)})

    %ReadingCompletion{user_id: user.id, reading_id: reading.id}
    |> ReadingCompletion.changeset(attrs)
    |> Repo.insert!()
  end

  @doc """
  A two-speaker dialogue, the way a pack's `dialogues:` builds one: each
  speaker declares a display name and the voice their lines are spoken with.
  """
  def dialogue_fixture(%Deck{} = deck, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    attrs =
      Enum.into(attrs, %{
        slug: "dialogue-#{n}",
        title: "Dialogue #{n}",
        title_ko: "대화 #{n}",
        level: 1,
        position: n,
        speakers: %{
          "minsu" => %{"name" => "민수", "voice" => "voice-a"},
          "yeseul" => %{"name" => "예슬", "voice" => "voice-b"}
        },
        lines: [
          %{"speaker" => "minsu", "korean" => "안녕하세요!", "translation" => "Hello!"},
          %{"speaker" => "yeseul", "korean" => "반갑습니다.", "translation" => "Nice to meet you."}
        ]
      })

    %Dialogue{deck_id: deck.id}
    |> Dialogue.import_changeset(attrs)
    |> Repo.insert!()
  end

  @doc """
  Declares `item` as a vocabulary dependency of `dialogue`, the way the
  importer would after resolving a pack's `dependencies: items:`.
  """
  def dialogue_item_dependency_fixture(%Dialogue{} = dialogue, %Item{} = item) do
    %DialogueItemDependency{dialogue_id: dialogue.id, item_id: item.id}
    |> Repo.insert!()
  end

  @doc """
  Declares `point` as a grammar dependency of `dialogue`, the way the
  importer would after resolving a pack's `dependencies: grammar_points:`.
  """
  def dialogue_grammar_dependency_fixture(%Dialogue{} = dialogue, %GrammarPoint{} = point) do
    %DialogueGrammarDependency{dialogue_id: dialogue.id, grammar_point_id: point.id}
    |> Repo.insert!()
  end

  def dialogue_completion_fixture(
        %Hanguko.Accounts.User{} = user,
        %Dialogue{} = dialogue,
        attrs \\ %{}
      ) do
    attrs = Enum.into(attrs, %{completed_at: DateTime.utc_now(:second)})

    %DialogueCompletion{user_id: user.id, dialogue_id: dialogue.id}
    |> DialogueCompletion.changeset(attrs)
    |> Repo.insert!()
  end
end
