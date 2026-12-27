defmodule Hanguko.Content.Importer.PlannerTest do
  use ExUnit.Case, async: true

  alias Hanguko.Content.Deck
  alias Hanguko.Content.Importer.Planner

  test "plans changesets for decks and items without existing records" do
    packs = [
      %{
        file: "vocab/food.yml",
        slug: "food",
        deck: %{
          "slug" => "food",
          "title" => "Food",
          "kind" => "vocab",
          "level" => 1,
          "position" => 0,
          "retired" => false
        },
        items: [
          {"food.yml: item 1 (사과)",
           %{
             "source_key" => "food/사과",
             "korean" => "사과",
             "meaning" => "apple",
             "kind" => "word",
             "position" => 1,
             "retired" => false,
             "tags" => [],
             "metadata" => %{}
           }, []}
        ],
        grammar: []
      }
    ]

    assert {:ok, [planned]} = Planner.plan(packs)
    assert planned.slug == "food"
    assert planned.deck.valid?
    assert [{_label, item_cs}] = planned.items
    assert item_cs.valid?
  end

  test "diffs against existing records in memory" do
    existing_deck = %Deck{id: 42, slug: "food", title: "Old Food"}

    packs = [
      %{
        file: "vocab/food.yml",
        slug: "food",
        deck: %{"slug" => "food", "title" => "Food", "kind" => "vocab"},
        items: [],
        grammar: []
      }
    ]

    assert {:ok, [planned]} = Planner.plan(packs, %{decks: %{"food" => existing_deck}})
    assert planned.deck.data.id == 42
  end

  test "detects duplicate deck slugs, grammar slugs, and item keys" do
    packs = [
      %{
        file: "a.yml",
        slug: "dupe",
        deck: %{"slug" => "dupe", "title" => "A", "kind" => "vocab"},
        items: [
          {"a.yml: item 1 (배)",
           %{
             "source_key" => "dupe/배",
             "korean" => "배",
             "meaning" => "pear",
             "kind" => "word",
             "position" => 1
           }, []}
        ],
        grammar: []
      },
      %{
        file: "b.yml",
        slug: "dupe",
        deck: %{"slug" => "dupe", "title" => "B", "kind" => "vocab"},
        items: [
          {"b.yml: item 1 (배)",
           %{
             "source_key" => "dupe/배",
             "korean" => "배",
             "meaning" => "boat",
             "kind" => "word",
             "position" => 1
           }, []}
        ],
        grammar: []
      }
    ]

    assert {:error, errors} = Planner.plan(packs)
    assert ~s[duplicate deck slug "dupe" (add an explicit `key` to one of them)] in errors
    assert ~s[duplicate item key "dupe/배" (add an explicit `key` to one of them)] in errors
  end
end
