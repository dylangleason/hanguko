defmodule Hanguko.Content.Importer.ValidatorTest do
  use ExUnit.Case, async: true

  alias Hanguko.Content.Importer.Validator

  test "validates pack, generating source keys and positions" do
    raw = [
      %{
        file: "vocab/food.yml",
        doc: %{
          "deck" => %{"slug" => "food", "title" => "Food", "kind" => "vocab"},
          "defaults" => %{"kind" => "word", "part_of_speech" => "noun"},
          "items" => [
            %{"korean" => "사과", "meaning" => "apple"},
            %{"key" => "pear", "korean" => "배", "meaning" => "pear"}
          ]
        }
      }
    ]

    assert {:ok, [pack]} = Validator.validate(raw)
    assert pack.file == "vocab/food.yml"
    assert pack.slug == "food"
    assert pack.deck["title"] == "Food"
    assert pack.deck["level"] == 1
    assert pack.deck["retired"] == false

    assert [item1, item2] = pack.items
    assert {label1, attrs1, []} = item1
    assert label1 =~ "item 1 (사과)"
    assert attrs1["source_key"] == "food/사과"
    assert attrs1["position"] == 1
    assert attrs1["kind"] == "word"

    assert {_label2, attrs2, []} = item2
    assert attrs2["source_key"] == "food/pear"
    assert attrs2["position"] == 2
  end

  test "rejects missing top-level deck map" do
    raw = [%{file: "bad.yml", doc: %{"items" => []}}]
    assert {:error, [error]} = Validator.validate(raw)
    assert error == "bad.yml: expected a top-level `deck` map"
  end

  test "rejects shape errors and unknown keys" do
    raw = [
      %{
        file: "bad.yml",
        doc: %{
          "deck" => %{"slug" => "bad", "title" => "Bad", "extra" => "nope"},
          "items" => "not a list"
        }
      }
    ]

    assert {:error, errors} = Validator.validate(raw)
    assert "bad.yml: `items` must be a list" in errors
  end

  test "validates variants and links" do
    raw = [
      %{
        file: "phrases.yml",
        doc: %{
          "deck" => %{"slug" => "phrases", "title" => "Phrases"},
          "items" => [
            %{"korean" => "안녕", "meaning" => "hi", "metadata" => %{"variant_of" => "안녕"}},
            %{
              "korean" => "반가워",
              "meaning" => "nice to meet you",
              "metadata" => %{"variant_of" => "없는것"}
            }
          ]
        }
      }
    ]

    assert {:error, errors} = Validator.validate(raw)
    assert "phrases.yml: item 1 (안녕): variant_of can't point at the item itself" in errors
    assert ~s[phrases.yml: item 2 (반가워): variant_of "없는것" is not an item in this deck] in errors
  end
end
