defmodule Hanguko.Content.Importer.PackTest do
  use ExUnit.Case, async: true

  alias Hanguko.Content.Importer.Pack
  alias Hanguko.Content.Item

  describe "all_items/1" do
    test "flattens plain items and grammar point examples in file order" do
      pack = %{
        items: [
          {"item 1", %{"source_key" => "food/apple"}, []},
          {"item 2", %{"source_key" => "food/pear"}, []}
        ],
        grammar: [
          %{
            slug: "grammar-1",
            examples: [
              {"example 1", %{"source_key" => "food/sentence-1"}, []},
              {"example 2", %{"source_key" => "food/sentence-2"}, []}
            ]
          }
        ]
      }

      items = Pack.all_items(pack)
      assert length(items) == 4
      assert Enum.map(items, &elem(&1, 0)) == ["item 1", "item 2", "example 1", "example 2"]
    end

    test "works when items are changeset tuples" do
      cs1 =
        Item.import_changeset(%Item{}, %{
          "source_key" => "food/apple",
          "korean" => "사과",
          "meaning" => "apple"
        })

      cs2 =
        Item.import_changeset(%Item{}, %{
          "source_key" => "food/pear",
          "korean" => "배",
          "meaning" => "pear"
        })

      pack = %{
        items: [{"item 1", cs1}],
        grammar: [%{slug: "grammar-1", examples: [{"example 1", cs2}]}]
      }

      items = Pack.all_items(pack)
      assert length(items) == 2
      assert Enum.map(items, &elem(&1, 0)) == ["item 1", "example 1"]
    end
  end

  describe "source_key/1 and all_source_keys/1" do
    test "extracts source keys from both built tuples and changeset tuples" do
      built_pack = %{
        items: [{"item 1", %{"source_key" => "food/apple"}, []}],
        grammar: [
          %{
            slug: "grammar-1",
            examples: [{"example 1", %{"source_key" => "food/sentence-1"}, []}]
          }
        ]
      }

      assert Pack.all_source_keys([built_pack]) == ["food/apple", "food/sentence-1"]

      cs1 =
        Item.import_changeset(%Item{}, %{
          "source_key" => "food/apple",
          "korean" => "사과",
          "meaning" => "apple"
        })

      cs2 =
        Item.import_changeset(%Item{}, %{
          "source_key" => "food/sentence-1",
          "korean" => "문장",
          "meaning" => "sentence"
        })

      changeset_pack = %{
        items: [{"item 1", cs1}],
        grammar: [
          %{
            slug: "grammar-1",
            examples: [{"example 1", cs2}]
          }
        ]
      }

      assert Pack.all_source_keys([changeset_pack]) == ["food/apple", "food/sentence-1"]
      assert Pack.source_key({"item 1", cs1}) == "food/apple"
    end
  end
end
