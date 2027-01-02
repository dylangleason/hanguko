defmodule Hanguko.Content.DialogueTest do
  use Hanguko.DataCase, async: true

  alias Hanguko.Content.Dialogue

  @valid_attrs %{
    slug: "at-the-market",
    title: "At the Market",
    title_ko: "시장에 가서",
    level: 1,
    position: 1,
    speakers: %{
      "minsu" => %{"name" => "민수", "voice" => "ko-KR-Wavenet-A"},
      "yeseul" => %{"name" => "예슬", "voice" => "ko-KR-Wavenet-B"}
    },
    lines: [
      %{"speaker" => "minsu", "korean" => "안녕하세요!", "translation" => "Hello!"},
      %{"speaker" => "yeseul", "korean" => "반갑습니다.", "translation" => nil}
    ]
  }

  test "import_changeset is valid with valid attributes" do
    changeset = Dialogue.import_changeset(%Dialogue{}, @valid_attrs)
    assert changeset.valid?
  end

  test "import_changeset requires slug and title" do
    changeset = Dialogue.import_changeset(%Dialogue{}, %{})
    refute changeset.valid?
    assert "can't be blank" in errors_on(changeset).slug
    assert "can't be blank" in errors_on(changeset).title
  end

  test "import_changeset enforces slug format" do
    changeset = Dialogue.import_changeset(%Dialogue{}, Map.put(@valid_attrs, :slug, "At Market"))
    refute changeset.valid?
    assert "must be lowercase words separated by dashes" in errors_on(changeset).slug
  end

  test "import_changeset validates level is greater than 0" do
    changeset = Dialogue.import_changeset(%Dialogue{}, Map.put(@valid_attrs, :level, 0))
    refute changeset.valid?
    assert "must be greater than 0" in errors_on(changeset).level
  end

  test "import_changeset validates lines cannot be empty" do
    changeset = Dialogue.import_changeset(%Dialogue{}, Map.put(@valid_attrs, :lines, []))
    refute changeset.valid?
    assert "can't be blank" in errors_on(changeset).lines
  end

  test "import_changeset validates each line has non-empty speaker and korean text" do
    for line <- [
          %{},
          %{"korean" => "안녕하세요!"},
          %{"speaker" => "minsu"},
          %{"speaker" => "  ", "korean" => "안녕하세요!"},
          %{"speaker" => "minsu", "korean" => "   "}
        ] do
      changeset =
        Dialogue.import_changeset(%Dialogue{}, Map.put(@valid_attrs, :lines, [line]))

      refute changeset.valid?, inspect(line)

      assert "each line must be a map with non-empty `speaker` and `korean` text" in errors_on(
               changeset
             ).lines
    end
  end

  test "import_changeset validates speakers cannot be empty" do
    changeset = Dialogue.import_changeset(%Dialogue{}, Map.put(@valid_attrs, :speakers, %{}))
    refute changeset.valid?
    assert "can't be blank" in errors_on(changeset).speakers
  end

  test "import_changeset validates each speaker has a non-empty name and voice" do
    for speakers <- [
          %{"minsu" => %{"name" => "민수"}},
          %{"minsu" => %{"voice" => "ko-KR-Wavenet-A"}},
          %{"minsu" => %{"name" => "", "voice" => "ko-KR-Wavenet-A"}},
          %{"minsu" => %{"name" => "민수", "voice" => ""}},
          %{"minsu" => "not a map"}
        ] do
      changeset =
        Dialogue.import_changeset(%Dialogue{}, Map.put(@valid_attrs, :speakers, speakers))

      refute changeset.valid?, inspect(speakers)

      assert "each speaker must be a map with non-empty `name` and `voice`" in errors_on(
               changeset
             ).speakers
    end
  end

  test "import_changeset requires every line's speaker to be declared in speakers" do
    lines = [
      %{"speaker" => "minsu", "korean" => "안녕하세요!", "translation" => nil},
      %{"speaker" => "unknown", "korean" => "반갑습니다.", "translation" => nil}
    ]

    changeset = Dialogue.import_changeset(%Dialogue{}, Map.put(@valid_attrs, :lines, lines))
    refute changeset.valid?

    assert "speaker \"unknown\" is not declared in speakers" in errors_on(changeset).lines
  end
end
