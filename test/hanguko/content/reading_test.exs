defmodule Hanguko.Content.ReadingTest do
  use Hanguko.DataCase, async: true

  alias Hanguko.Content.Reading

  @valid_attrs %{
    slug: "sample-reading",
    title: "Sample Reading",
    title_ko: "샘플 읽기",
    paragraphs: [
      %{"korean" => "첫 번째 문단입니다.", "translation" => "This is the first paragraph."},
      %{"korean" => "두 번째 문단입니다.", "translation" => "This is the second paragraph."}
    ],
    level: 1,
    position: 1
  }

  describe "import_changeset/2" do
    test "valid with required attributes" do
      changeset = Reading.import_changeset(%Reading{}, @valid_attrs)
      assert changeset.valid?
    end

    test "validates required fields" do
      changeset = Reading.import_changeset(%Reading{}, %{})
      refute changeset.valid?

      assert %{
               slug: ["can't be blank"],
               title: ["can't be blank"],
               paragraphs: ["can't be blank"]
             } = errors_on(changeset)
    end

    test "validates slug format" do
      for invalid_slug <- [
            "Invalid Slug",
            "slug_with_underscores",
            "-leading-dash",
            "trailing-dash-"
          ] do
        changeset =
          Reading.import_changeset(%Reading{}, Map.put(@valid_attrs, :slug, invalid_slug))

        refute changeset.valid?
        assert %{slug: ["must be lowercase words separated by dashes"]} = errors_on(changeset)
      end
    end

    test "validates level is positive" do
      changeset = Reading.import_changeset(%Reading{}, Map.put(@valid_attrs, :level, 0))
      refute changeset.valid?
      assert %{level: ["must be greater than 0"]} = errors_on(changeset)
    end

    test "validates paragraphs cannot be empty" do
      changeset = Reading.import_changeset(%Reading{}, Map.put(@valid_attrs, :paragraphs, []))
      refute changeset.valid?
      assert %{paragraphs: ["can't be blank"]} = errors_on(changeset)
    end

    test "validates paragraph shape" do
      changeset =
        Reading.import_changeset(
          %Reading{},
          Map.put(@valid_attrs, :paragraphs, [%{"korean" => "", "translation" => "empty"}])
        )

      refute changeset.valid?

      assert %{paragraphs: ["each paragraph must be a map with a non-empty `korean` text"]} =
               errors_on(changeset)
    end
  end
end
