defmodule Hanguko.Content.Importer.ApplierTest do
  use Hanguko.DataCase, async: true

  alias Hanguko.Content.{Deck, Item}
  alias Hanguko.Content.Importer.Applier

  test "applies plan in a transaction and returns stats" do
    deck_cs =
      Deck.import_changeset(%Deck{}, %{
        "slug" => "food",
        "title" => "Food",
        "kind" => "vocab",
        "level" => 1,
        "position" => 0,
        "retired" => false
      })

    item_cs =
      Item.import_changeset(%Item{}, %{
        "source_key" => "food/사과",
        "korean" => "사과",
        "meaning" => "apple",
        "kind" => "word",
        "position" => 1,
        "retired" => false
      })

    plan = [
      %{
        file: "food.yml",
        slug: "food",
        deck: deck_cs,
        items: [{"food.yml: item 1 (사과)", item_cs}],
        grammar: []
      }
    ]

    assert {:ok, stats} = Applier.apply_plan(plan)
    assert stats.decks.created == 1
    assert stats.items.created == 1
    assert Repo.get_by(Deck, slug: "food")
    assert Repo.get_by(Item, source_key: "food/사과")
  end
end
