defmodule Hanguko.Content.ReadingTest do
  use Hanguko.DataCase, async: true

  alias Hanguko.Content.Reading

  @valid_attrs %{
    slug: "my-day",
    title: "My Day",
    title_ko: "나의 하루",
    level: 1,
    position: 1,
    paragraphs: [
      %{"korean" => "저는 아침 일곱 시에 일어나요.", "translation" => "I wake up at 7 in the morning."},
      %{"korean" => "그리고 아침을 먹어요.", "translation" => "And I eat breakfast."}
    ]
  }

  test "import_changeset is valid with valid attributes" do
    changeset = Reading.import_changeset(%Reading{}, @valid_attrs)
    assert changeset.valid?
  end

  test "import_changeset requires slug and title" do
    changeset = Reading.import_changeset(%Reading{}, %{})
    refute changeset.valid?
    assert "can't be blank" in errors_on(changeset).slug
    assert "can't be blank" in errors_on(changeset).title
  end

  test "import_changeset enforces slug format" do
    changeset = Reading.import_changeset(%Reading{}, Map.put(@valid_attrs, :slug, "My Day"))
    refute changeset.valid?
    assert "must be lowercase words separated by dashes" in errors_on(changeset).slug
  end

  test "import_changeset validates level is greater than 0" do
    changeset = Reading.import_changeset(%Reading{}, Map.put(@valid_attrs, :level, 0))
    refute changeset.valid?
    assert "must be greater than 0" in errors_on(changeset).level
  end

  test "import_changeset validates paragraphs cannot be empty" do
    changeset = Reading.import_changeset(%Reading{}, Map.put(@valid_attrs, :paragraphs, []))
    refute changeset.valid?
    assert "can't be blank" in errors_on(changeset).paragraphs
  end

  test "import_changeset validates each paragraph has non-empty korean text" do
    changeset =
      Reading.import_changeset(
        %Reading{},
        Map.put(@valid_attrs, :paragraphs, [%{"translation" => "Hello"}])
      )

    refute changeset.valid?

    assert "each paragraph must be a map with a non-empty `korean` text" in errors_on(changeset).paragraphs

    changeset =
      Reading.import_changeset(
        %Reading{},
        Map.put(@valid_attrs, :paragraphs, [%{"korean" => "   "}])
      )

    refute changeset.valid?

    assert "each paragraph must be a map with a non-empty `korean` text" in errors_on(changeset).paragraphs
  end
end
