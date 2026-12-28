defmodule Hanguko.ContentFixtures do
  @moduledoc """
  Test helpers for creating decks and items directly, without YAML packs.
  """

  alias Hanguko.Repo
  alias Hanguko.Content.{Deck, GrammarPoint, Item, Reading}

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

  def reading_fixture(deck_or_attrs \\ %{}, attrs \\ %{})

  def reading_fixture(%Deck{} = deck, attrs) do
    attrs = Enum.into(attrs, %{})
    n = System.unique_integer([:positive])

    paragraphs =
      Map.get(attrs, :paragraphs) ||
        [
          %{"korean" => "저는 한국어를 공부합니다.", "translation" => "I study Korean."},
          %{"korean" => "매일 새로운 단어를 배웁니다.", "translation" => "Every day I learn new words."}
        ]

    attrs =
      attrs
      |> Enum.into(%{
        slug: "reading-#{n}",
        title: "Reading #{n}",
        title_ko: "읽기 #{n}",
        paragraphs: paragraphs,
        level: 1,
        position: n
      })

    %Reading{deck_id: deck.id}
    |> Reading.import_changeset(attrs)
    |> Repo.insert!()
  end

  def reading_fixture(attrs, _) when is_map(attrs) or is_list(attrs) do
    attrs = Enum.into(attrs, %{})
    deck = Map.get_lazy(attrs, :deck, fn -> deck_fixture() end)
    reading_fixture(deck, Map.delete(attrs, :deck))
  end
end
