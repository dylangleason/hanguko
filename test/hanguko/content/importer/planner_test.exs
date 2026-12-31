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
        grammar: [],
        readings: []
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
        grammar: [],
        readings: []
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
        grammar: [
          %{
            label: "a.yml: grammar 1",
            slug: "dupe-point",
            attrs: %{
              "slug" => "dupe-point",
              "title" => "Point A",
              "pattern" => "P",
              "explanation" => "E",
              "level" => 1,
              "position" => 1
            },
            examples: []
          }
        ],
        readings: []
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
        grammar: [
          %{
            label: "b.yml: grammar 1",
            slug: "dupe-point",
            attrs: %{
              "slug" => "dupe-point",
              "title" => "Point B",
              "pattern" => "P",
              "explanation" => "E",
              "level" => 1,
              "position" => 1
            },
            examples: []
          }
        ],
        readings: []
      }
    ]

    assert {:error, errors} = Planner.plan(packs)
    assert ~s[duplicate deck slug "dupe"] in errors
    assert ~s[duplicate grammar slug "dupe-point"] in errors
    assert ~s[duplicate item key "dupe/배" (add an explicit `key` to one of them)] in errors
  end

  test "plans changesets for readings and detects duplicate reading slugs" do
    packs = [
      %{
        file: "readings.yml",
        slug: "reading-deck",
        deck: %{"slug" => "reading-deck", "title" => "Reading Deck", "kind" => "vocab"},
        items: [],
        grammar: [],
        readings: [
          %{
            label: "readings.yml: reading 1",
            slug: "my-reading",
            attrs: %{
              "slug" => "my-reading",
              "title" => "My Reading",
              "paragraphs" => [%{"korean" => "안녕하세요."}],
              "level" => 1,
              "position" => 1,
              "retired" => false
            },
            dependencies: %{items: [], grammar_points: []}
          },
          %{
            label: "readings.yml: reading 2",
            slug: "my-reading",
            attrs: %{
              "slug" => "my-reading",
              "title" => "Dupe Reading",
              "paragraphs" => [%{"korean" => "반갑습니다."}],
              "level" => 1,
              "position" => 2,
              "retired" => false
            },
            dependencies: %{items: [], grammar_points: []}
          }
        ]
      }
    ]

    assert {:error, errors} = Planner.plan(packs)

    assert ~s[duplicate reading slug "my-reading"] in errors
  end
end
