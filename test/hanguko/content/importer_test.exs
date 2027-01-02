defmodule Hanguko.Content.ImporterTest do
  use Hanguko.DataCase, async: true

  alias Hanguko.Content.{
    Deck,
    Dialogue,
    DialogueGrammarDependency,
    DialogueItemDependency,
    GrammarPoint,
    Importer,
    Item,
    Reading,
    ReadingGrammarDependency,
    ReadingItemDependency
  }

  @food """
  deck:
    slug: food
    title: Food
    title_ko: 음식
    kind: vocab
    position: 1
  defaults:
    kind: word
    part_of_speech: noun
  items:
    - korean: 사과
      romanization: sagwa
      meaning: apple
    - korean: 물
      romanization: mul
      meaning: water
      tags: [drinks]
    - key: bae-pear
      korean: 배
      meaning: pear
  """

  @greetings """
  deck:
    slug: greetings
    title: Greetings
    kind: phrases
  items:
    - korean: 안녕하세요
      kind: phrase
      meaning: hello
      metadata:
        politeness: polite
  """

  @grammar """
  deck:
    slug: grammar-basics
    title: Sentence basics
    kind: sentences
  items:
    - kind: sentence
      korean: 안녕히 계세요.
      meaning: Goodbye.
  grammar:
    - slug: want-go-sipda
      title: -고 싶다
      pattern: 동사 어간 + 고 싶어요
      summary: Saying what you want to do.
      explanation: |
        Attach **-고 싶어요** to a verb stem.
      formation:
        - when: Any verb stem
          form: -고 싶어요
          example: 먹다 → 먹고 싶어요
      examples:
        - korean: 한국에 가고 싶어요.
          meaning: I want to go to Korea.
          cloze: 고 싶어요
        - korean: 김치찌개를 먹고 싶어요.
          meaning: I want to eat kimchi stew.
          cloze: 고 싶어요
  """

  defp write_packs(dir, packs) do
    for {name, yaml} <- packs do
      path = Path.join(dir, name)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, yaml)
    end

    dir
  end

  defp items_by_key, do: Item |> Repo.all() |> Map.new(&{&1.source_key, &1})

  @tag :tmp_dir
  test "imports decks and items, applying defaults and file order", %{tmp_dir: dir} do
    write_packs(dir, %{"vocab/food.yml" => @food, "greetings.yml" => @greetings})

    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.decks == %{created: 2, updated: 0, unchanged: 0, retired: 0}
    assert stats.items == %{created: 4, updated: 0, unchanged: 0, retired: 0}

    items = items_by_key()
    apple = items["food/사과"]
    assert apple.kind == :word
    assert apple.part_of_speech == "noun"
    assert apple.position == 1
    assert items["food/물"].tags == ["drinks"]
    assert items["food/bae-pear"].korean == "배"
    assert items["greetings/안녕하세요"].metadata == %{"politeness" => "polite"}

    food = Repo.get_by!(Deck, slug: "food")
    assert food.title_ko == "음식"
    assert food.level == 1
    assert apple.deck_id == food.id
  end

  @tag :tmp_dir
  test "re-importing unchanged packs writes nothing", %{tmp_dir: dir} do
    write_packs(dir, %{"food.yml" => @food})
    assert {:ok, _} = Importer.import_dir(dir)
    before = Repo.all(Item)

    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.decks == %{created: 0, updated: 0, unchanged: 1, retired: 0}
    assert stats.items == %{created: 0, updated: 0, unchanged: 3, retired: 0}
    assert Repo.all(Item) == before
  end

  @tag :tmp_dir
  test "updates changed items and retires removed ones, keeping their ids", %{tmp_dir: dir} do
    write_packs(dir, %{"food.yml" => @food, "greetings.yml" => @greetings})
    {:ok, _} = Importer.import_dir(dir)
    %{"food/사과" => apple, "food/물" => water} = items_by_key()

    File.rm!(Path.join(dir, "greetings.yml"))

    File.write!(
      Path.join(dir, "food.yml"),
      @food
      |> String.replace("meaning: apple", "meaning: apple; apples")
      |> String.replace("  - key: bae-pear\n    korean: 배\n    meaning: pear\n", "")
    )

    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.decks == %{created: 0, updated: 0, unchanged: 1, retired: 1}
    assert stats.items == %{created: 0, updated: 1, unchanged: 1, retired: 2}

    items = items_by_key()
    assert items["food/사과"].id == apple.id
    assert items["food/사과"].meaning == "apple; apples"
    assert items["food/물"] == water
    assert items["food/bae-pear"].retired
    assert items["greetings/안녕하세요"].retired
    assert Repo.get_by!(Deck, slug: "greetings").retired
  end

  @tag :tmp_dir
  test "restores retired items when they come back", %{tmp_dir: dir} do
    write_packs(dir, %{"food.yml" => @food})
    {:ok, _} = Importer.import_dir(dir)
    File.write!(Path.join(dir, "food.yml"), String.replace(@food, "- korean: 물", "- korean: 우유"))
    {:ok, _} = Importer.import_dir(dir)
    assert items_by_key()["food/물"].retired

    File.write!(Path.join(dir, "food.yml"), @food)
    assert {:ok, %{items: %{updated: 1}}} = Importer.import_dir(dir)
    refute items_by_key()["food/물"].retired
  end

  @tag :tmp_dir
  test "treats empty tags and metadata as none", %{tmp_dir: dir} do
    write_packs(dir, %{
      "letters.yml" => """
      deck: {slug: letters, title: Letters, kind: hangeul}
      defaults:
        kind: jamo
        tags: [consonant]
        metadata: {name: default}
      items:
        - korean: ㄱ
          meaning: g
          tags:
          metadata:
      """
    })

    assert {:ok, _} = Importer.import_dir(dir)
    assert %{tags: [], metadata: %{}} = items_by_key()["letters/ㄱ"]
    assert {:ok, %{items: %{unchanged: 1}}} = Importer.import_dir(dir)
  end

  @tag :tmp_dir
  test "imports text longer than 255 characters", %{tmp_dir: dir} do
    sentence = String.duplicate("저는 매일 아침에 커피를 마셔요. ", 20)
    meaning = String.duplicate("I drink coffee every morning. ", 20)
    assert String.length(sentence) > 255 and String.length(meaning) > 255

    write_packs(dir, %{
      "sentences.yml" => """
      deck: {slug: sentences, title: Sentences, kind: sentences}
      items:
        - kind: sentence
          korean: "#{sentence}"
          meaning: "#{meaning}"
      """
    })

    assert {:ok, %{items: %{created: 1}}} = Importer.import_dir(dir)
    assert %{korean: ^sentence, meaning: ^meaning} = items_by_key()["sentences/#{sentence}"]
  end

  @tag :tmp_dir
  test "imports grammar points with their example sentences", %{tmp_dir: dir} do
    write_packs(dir, %{"grammar.yml" => @grammar})

    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.grammar_points == %{created: 1, updated: 0, unchanged: 0, retired: 0}
    assert stats.items == %{created: 3, updated: 0, unchanged: 0, retired: 0}

    point = Repo.get_by!(GrammarPoint, slug: "want-go-sipda")
    assert point.title == "-고 싶다"
    assert point.explanation =~ "**-고 싶어요**"
    assert [%{"when" => "Any verb stem", "form" => "-고 싶어요"}] = point.formation

    items = items_by_key()
    example = items["grammar-basics/한국에 가고 싶어요."]
    assert example.kind == :sentence
    assert example.cloze == "고 싶어요"
    assert example.grammar_point_id == point.id
    # Examples are numbered after the pack's own items.
    assert items["grammar-basics/안녕히 계세요."].position == 1
    assert example.position == 2
    assert is_nil(items["grammar-basics/안녕히 계세요."].grammar_point_id)

    assert {:ok, %{grammar_points: %{unchanged: 1}, items: %{unchanged: 3}}} =
             Importer.import_dir(dir)
  end

  @tag :tmp_dir
  test "retires grammar points that leave the packs", %{tmp_dir: dir} do
    write_packs(dir, %{"grammar.yml" => @grammar})
    {:ok, _} = Importer.import_dir(dir)
    point = Repo.get_by!(GrammarPoint, slug: "want-go-sipda")

    write_packs(dir, %{"grammar.yml" => @food})
    assert {:ok, %{grammar_points: %{retired: 1}}} = Importer.import_dir(dir)

    reloaded = Repo.get!(GrammarPoint, point.id)
    assert reloaded.retired
    # The sentences keep pointing at it, so users' cards survive.
    assert items_by_key()["grammar-basics/한국에 가고 싶어요."].grammar_point_id == point.id
  end

  @tag :tmp_dir
  test "an example moved out of a grammar point stops being one", %{tmp_dir: dir} do
    write_packs(dir, %{"grammar.yml" => @grammar})
    {:ok, _} = Importer.import_dir(dir)
    assert items_by_key()["grammar-basics/한국에 가고 싶어요."].grammar_point_id

    # The same sentence, now a plain item of the deck.
    write_packs(dir, %{
      "grammar.yml" => """
      deck: {slug: grammar-basics, title: Sentence basics, kind: sentences}
      items:
        - kind: sentence
          korean: 한국에 가고 싶어요.
          meaning: I want to go to Korea.
      """
    })

    assert {:ok, _} = Importer.import_dir(dir)
    item = items_by_key()["grammar-basics/한국에 가고 싶어요."]
    assert is_nil(item.grammar_point_id)
    assert is_nil(item.cloze)
    refute item.retired
  end

  @tag :tmp_dir
  test "a grammar point keeps the position its pack gives it", %{tmp_dir: dir} do
    write_packs(dir, %{
      "grammar.yml" =>
        String.replace(
          @grammar,
          "  - slug: want-go-sipda",
          "  - slug: want-go-sipda\n    position: 7\n    level: 3"
        )
    })

    assert {:ok, _} = Importer.import_dir(dir)
    point = Repo.get_by!(GrammarPoint, slug: "want-go-sipda")
    assert point.position == 7
    assert point.level == 3
  end

  @tag :tmp_dir
  test "reports a pack whose items aren't a list", %{tmp_dir: dir} do
    write_packs(dir, %{
      "bad.yml" => """
      deck: {slug: bad, title: Bad, kind: vocab}
      items: 사과
      """
    })

    assert {:error, ["bad.yml: `items` must be a list"]} = Importer.import_dir(dir)
  end

  @tag :tmp_dir
  test "rejects a cloze that isn't in its sentence", %{tmp_dir: dir} do
    write_packs(dir, %{
      "grammar.yml" => String.replace(@grammar, "cloze: 고 싶어요\n", "cloze: 고 있어요\n", global: false)
    })

    assert {:error, errors} = Importer.import_dir(dir)

    assert ("grammar.yml: grammar 1 (want-go-sipda) example 1 (한국에 가고 싶어요.): " <>
              "cloze \"고 있어요\" does not appear in \"한국에 가고 싶어요.\"") in errors

    assert Repo.aggregate(GrammarPoint, :count) == 0
  end

  @tag :tmp_dir
  test "rejects a grammar point with no examples", %{tmp_dir: dir} do
    write_packs(dir, %{
      "empty.yml" => """
      deck: {slug: empty, title: Empty, kind: sentences}
      grammar:
        - slug: no-examples
          title: -지만
          pattern: 어간 + 지만
          explanation: But.
      """
    })

    assert {:error, errors} = Importer.import_dir(dir)
    assert "empty.yml: grammar 1 (no-examples): needs at least one example" in errors
    assert Repo.aggregate(GrammarPoint, :count) == 0
  end

  @tag :tmp_dir
  test "reports every error with its file and writes nothing", %{tmp_dir: dir} do
    write_packs(dir, %{
      "good.yml" => @food,
      "bad.yml" => """
      deck:
        slug: Bad Slug
        title: Bad
        kind: vocab
      items:
        - korean: hello
          meaning: not korean
          kind: word
        - korean: 좋다
          kind: word
          meanng: good
      """
    })

    assert {:error, errors} = Importer.import_dir(dir)
    assert "bad.yml: item 2 (좋다): unknown keys meanng" in errors
    assert Repo.aggregate(Deck, :count) == 0

    File.write!(
      Path.join(dir, "bad.yml"),
      String.replace(File.read!(Path.join(dir, "bad.yml")), "meanng", "meaning")
    )

    assert {:error, errors} = Importer.import_dir(dir)
    assert "bad.yml: deck: slug must be lowercase words separated by dashes" in errors
    assert "bad.yml: item 1 (hello): korean must contain Hangul" in errors
    assert Repo.aggregate(Deck, :count) == 0
  end

  @tag :tmp_dir
  test "rejects duplicate keys and malformed YAML", %{tmp_dir: dir} do
    write_packs(dir, %{
      "dupes.yml" => """
      deck: {slug: dupes, title: Dupes, kind: vocab}
      items:
        - {korean: 배, meaning: pear, kind: word}
        - {korean: 배, meaning: boat, kind: word}
      """,
      "broken.yml" => "deck: [unclosed"
    })

    assert {:error, errors} = Importer.import_dir(dir)
    assert Enum.any?(errors, &String.starts_with?(&1, "broken.yml:"))

    File.rm!(Path.join(dir, "broken.yml"))
    assert {:error, [error]} = Importer.import_dir(dir)
    assert error =~ ~s(duplicate item key "dupes/배")
  end

  @variants """
  deck:
    slug: greetings
    title: Greetings
    kind: phrases
  defaults:
    kind: phrase
  items:
    - korean: 잘 지냈어요?
      meaning: how have you been?
      metadata:
        politeness: polite
    - korean: 잘 지냈어?
      meaning: how have you been?
      metadata:
        politeness: casual
        variant_of: 잘 지냈어요?
  """

  @tag :tmp_dir
  test "links a phrase to its variant by the variant's full key", %{tmp_dir: dir} do
    write_packs(dir, %{"greetings.yml" => @variants})

    assert {:ok, _} = Importer.import_dir(dir)
    casual = items_by_key()["greetings/잘 지냈어?"]
    assert casual.metadata["variant_of"] == "greetings/잘 지냈어요?"

    assert {:ok, %{items: %{created: 0, updated: 0, unchanged: 2}}} = Importer.import_dir(dir)
  end

  @tag :tmp_dir
  test "rejects a variant that isn't another item in the deck", %{tmp_dir: dir} do
    write_packs(dir, %{
      "greetings.yml" => """
      deck:
        slug: greetings
        title: Greetings
        kind: phrases
      defaults:
        kind: phrase
      items:
        - korean: 안녕
          meaning: hi
          metadata:
            variant_of: 안녕하세요
        - korean: 잘 자
          meaning: good night
          metadata:
            variant_of: 잘 자
      """
    })

    assert {:error, errors} = Importer.import_dir(dir)

    assert ~s[greetings.yml: item 1 (안녕): variant_of "안녕하세요" is not an item in this deck] in errors

    assert "greetings.yml: item 2 (잘 자): variant_of can't point at the item itself" in errors
    assert Repo.aggregate(Item, :count) == 0
  end

  @tag :tmp_dir
  test "rejects a pair of variants linked from both sides", %{tmp_dir: dir} do
    both_ways =
      String.replace(
        @variants,
        "      politeness: polite\n",
        "      politeness: polite\n      variant_of: 잘 지냈어?\n"
      )

    write_packs(dir, %{"greetings.yml" => both_ways})

    assert {:error, errors} = Importer.import_dir(dir)

    assert errors == [
             ~s[greetings.yml: item 2 (잘 지냈어?): variant_of "잘 지냈어요?" already names this item as its variant; link the pair from one side only]
           ]
  end

  @sentence_variants """
  deck: {slug: grammar-basics, title: Sentence basics, kind: sentences}
  items:
    - kind: sentence
      korean: 학생이에요.
      meaning: I'm a student.
      metadata:
        politeness: polite
        variant_of: 학생입니다.
  grammar:
    - slug: ieyo
      title: 이에요 / 예요
      pattern: N + 이에요/예요
      explanation: Attach it to the noun.
      examples:
        - korean: 학생입니다.
          meaning: I am a student.
          cloze: 입니다
          metadata:
            politeness: formal
  """

  @tag :tmp_dir
  test "a variant may be one of the pack's grammar examples", %{tmp_dir: dir} do
    write_packs(dir, %{"grammar.yml" => @sentence_variants})

    assert {:ok, _} = Importer.import_dir(dir)
    item = items_by_key()["grammar-basics/학생이에요."]
    assert item.metadata["variant_of"] == "grammar-basics/학생입니다."
  end

  @tag :tmp_dir
  test "checks the variants of grammar examples too", %{tmp_dir: dir} do
    broken =
      String.replace(
        @sentence_variants,
        "          politeness: formal\n",
        "          politeness: formal\n          variant_of: 학생이야.\n"
      )

    write_packs(dir, %{"grammar.yml" => broken})

    assert {:error, errors} = Importer.import_dir(dir)

    assert ~s[grammar.yml: grammar 1 (ieyo) example 1 (학생입니다.): variant_of "학생이야." is not an item in this deck] in errors
  end

  @tag :tmp_dir
  test "rejects a speech level that doesn't exist", %{tmp_dir: dir} do
    write_packs(dir, %{"greetings.yml" => String.replace(@variants, "casual", "informal")})

    assert {:error, errors} = Importer.import_dir(dir)

    assert ~s[greetings.yml: item 2 (잘 지냈어?): metadata politeness "informal" is not one of formal, polite, casual] in errors
  end

  @tag :tmp_dir
  test "fails when there are no packs", %{tmp_dir: dir} do
    assert {:error, [error]} = Importer.import_dir(dir)
    assert error =~ "no content packs"
  end

  @reading_pack """
  deck:
    slug: daily-life
    title: Daily Life
    title_ko: 일상 생활
    kind: vocab
    position: 1
  readings:
    - slug: daily-routine
      title: Daily Routine
      title_ko: 하루 일과
      position: 1
      paragraphs:
        - korean: 저는 아침 일곱 시에 일어나요.
          translation: I wake up at 7 in the morning.
        - korean: 아침을 먹고 학교에 가요.
          translation: I eat breakfast and go to school.
    - slug: at-the-cafe
      title: At the Cafe
      paragraphs:
        - korean: 저는 카페에서 커피를 마셔요.
  """

  @tag :tmp_dir
  test "imports readings and associates them with their deck", %{tmp_dir: dir} do
    write_packs(dir, %{"daily_life.yml" => @reading_pack})

    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.readings == %{created: 2, updated: 0, unchanged: 0, retired: 0}

    deck = Repo.get_by!(Deck, slug: "daily-life")
    routine = Repo.get_by!(Reading, slug: "daily-routine")
    assert routine.deck_id == deck.id
    assert routine.title == "Daily Routine"
    assert routine.title_ko == "하루 일과"
    assert routine.position == 1
    assert length(routine.paragraphs) == 2
    assert hd(routine.paragraphs)["korean"] == "저는 아침 일곱 시에 일어나요."
    assert hd(routine.paragraphs)["translation"] == "I wake up at 7 in the morning."

    cafe = Repo.get_by!(Reading, slug: "at-the-cafe")
    assert cafe.deck_id == deck.id
    assert cafe.title == "At the Cafe"
    assert cafe.title_ko == nil
    assert cafe.position == 2
  end

  @tag :tmp_dir
  test "re-importing unchanged readings writes nothing", %{tmp_dir: dir} do
    write_packs(dir, %{"daily_life.yml" => @reading_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.readings == %{created: 0, updated: 0, unchanged: 2, retired: 0}
  end

  @tag :tmp_dir
  test "updates changed readings and retires removed ones, keeping their ids", %{tmp_dir: dir} do
    write_packs(dir, %{"daily_life.yml" => @reading_pack})
    assert {:ok, _} = Importer.import_dir(dir)
    original_routine = Repo.get_by!(Reading, slug: "daily-routine")
    original_cafe = Repo.get_by!(Reading, slug: "at-the-cafe")

    updated_pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    readings:
      - slug: daily-routine
        title: My Daily Routine
        paragraphs:
          - korean: 저는 아침 일곱 시에 일어나요.
    """

    write_packs(dir, %{"daily_life.yml" => updated_pack})
    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.readings == %{created: 0, updated: 1, unchanged: 0, retired: 1}

    updated_routine = Repo.get_by!(Reading, slug: "daily-routine")
    assert updated_routine.id == original_routine.id
    assert updated_routine.title == "My Daily Routine"
    refute updated_routine.retired

    retired_cafe = Repo.get_by!(Reading, slug: "at-the-cafe")
    assert retired_cafe.id == original_cafe.id
    assert retired_cafe.retired
  end

  @tag :tmp_dir
  test "rejects duplicate reading slugs within the same pack", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    readings:
      - slug: daily-routine
        title: Routine One
        paragraphs:
          - korean: 안녕하세요.
      - slug: daily-routine
        title: Routine Two
        paragraphs:
          - korean: 반갑습니다.
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert ~s[duplicate reading slug "daily-routine"] in errors
  end

  @tag :tmp_dir
  test "rejects duplicate reading slugs across different packs", %{tmp_dir: dir} do
    pack1 = """
    deck:
      slug: pack-one
      title: Pack One
      kind: vocab
    readings:
      - slug: shared-reading
        title: Reading One
        paragraphs:
          - korean: 안녕하세요.
    """

    pack2 = """
    deck:
      slug: pack-two
      title: Pack Two
      kind: vocab
    readings:
      - slug: shared-reading
        title: Reading Two
        paragraphs:
          - korean: 반갑습니다.
    """

    write_packs(dir, %{"pack1.yml" => pack1, "pack2.yml" => pack2})
    assert {:error, errors} = Importer.import_dir(dir)

    assert ~s[duplicate reading slug "shared-reading"] in errors
  end

  @tag :tmp_dir
  test "rejects a reading without paragraphs", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    readings:
      - slug: no-paragraphs
        title: No Paragraphs
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "daily_life.yml: reading 1 (no-paragraphs): needs at least one paragraph" in errors
  end

  @tag :tmp_dir
  test "rejects unknown keys in reading definition", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    readings:
      - slug: valid-slug
        title: Valid Title
        unknown_key: invalid
        paragraphs:
          - korean: 안녕하세요.
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "daily_life.yml: reading 1 (valid-slug): unknown keys unknown_key" in errors
  end

  @tag :tmp_dir
  test "normalizes english key and bare-string paragraph shorthand", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    readings:
      - slug: paragraph-formats
        title: Paragraph Formats
        paragraphs:
          - 저는 학생이에요.
          - korean: 만나서 반가워요.
            english: Nice to meet you.
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:ok, _stats} = Importer.import_dir(dir)

    reading = Repo.get_by!(Reading, slug: "paragraph-formats")

    assert reading.paragraphs == [
             %{"korean" => "저는 학생이에요.", "translation" => nil},
             %{"korean" => "만나서 반가워요.", "translation" => "Nice to meet you."}
           ]
  end

  @tag :tmp_dir
  test "rejects a pack when readings is not a list", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    readings: "not-a-list"
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "daily_life.yml: `readings` must be a list" in errors
  end

  @tag :tmp_dir
  test "rejects a pack with empty items, grammar, readings, and dialogues", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    items: []
    grammar: []
    readings: []
    dialogues: []
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)

    assert "daily_life.yml: needs `items`, `grammar`, `readings`, `dialogues`, or any combination" in errors
  end

  @tag :tmp_dir
  test "rejects unknown keys in reading paragraphs", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    readings:
      - slug: valid-slug
        title: Valid Title
        paragraphs:
          - korean: 안녕하세요.
            meaning: Hello.
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "daily_life.yml: reading 1 (valid-slug) paragraph 1: unknown keys meaning" in errors
  end

  @tag :tmp_dir
  test "rejects non-text translations in reading paragraphs", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    readings:
      - slug: valid-slug
        title: Valid Title
        paragraphs:
          - korean: 안녕하세요.
            translation: 42
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)

    assert "daily_life.yml: reading 1 (valid-slug) paragraph 1: translation must be text" in errors
  end

  @dependency_pack """
  deck:
    slug: food
    title: Food
    kind: vocab
    position: 1
  defaults:
    kind: word
  items:
    - korean: 사과
      meaning: apple
    - korean: 계란
      meaning: egg
  grammar:
    - slug: ieyo
      title: 이에요 / 예요
      pattern: N + 이에요/예요
      explanation: |
        Marking a noun as a statement.
      examples:
        - korean: 학생이에요.
          meaning: I am a student.
          cloze: 이에요
  readings:
    - slug: market-day
      title: Market Day
      paragraphs:
        - korean: 사과와 계란을 삽니다.
      dependencies:
        items:
          - 사과
          - food/계란
        grammar_points:
          - ieyo
  """

  @tag :tmp_dir
  test "imports reading dependencies, resolving item and grammar references", %{
    tmp_dir: dir
  } do
    write_packs(dir, %{"food.yml" => @dependency_pack})

    assert {:ok, _stats} = Importer.import_dir(dir)

    reading = Repo.get_by!(Reading, slug: "market-day")
    apple = Repo.get_by!(Item, source_key: "food/사과")
    egg = Repo.get_by!(Item, source_key: "food/계란")
    point = Repo.get_by!(GrammarPoint, slug: "ieyo")

    item_deps =
      Repo.all(
        from d in ReadingItemDependency,
          where: d.reading_id == ^reading.id,
          order_by: [asc: d.item_id]
      )

    assert item_deps |> Enum.map(& &1.item_id) |> Enum.sort() == Enum.sort([apple.id, egg.id])

    grammar_deps =
      Repo.all(from d in ReadingGrammarDependency, where: d.reading_id == ^reading.id)

    assert Enum.map(grammar_deps, & &1.grammar_point_id) == [point.id]
  end

  @tag :tmp_dir
  test "re-importing unchanged reading dependencies writes nothing", %{tmp_dir: dir} do
    write_packs(dir, %{"food.yml" => @dependency_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    before = {Repo.all(ReadingItemDependency), Repo.all(ReadingGrammarDependency)}

    assert {:ok, _} = Importer.import_dir(dir)

    assert {Repo.all(ReadingItemDependency), Repo.all(ReadingGrammarDependency)} == before
  end

  @tag :tmp_dir
  test "syncs reading dependencies when the pack changes", %{tmp_dir: dir} do
    write_packs(dir, %{"food.yml" => @dependency_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    reading = Repo.get_by!(Reading, slug: "market-day")
    apple = Repo.get_by!(Item, source_key: "food/사과")
    egg = Repo.get_by!(Item, source_key: "food/계란")

    # 사과 drops out, 계란 stays, and the grammar dependency is removed.
    updated_pack = """
    deck:
      slug: food
      title: Food
      kind: vocab
      position: 1
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
      - korean: 계란
        meaning: egg
    grammar:
      - slug: ieyo
        title: 이에요 / 예요
        pattern: N + 이에요/예요
        explanation: |
          Marking a noun as a statement.
        examples:
          - korean: 학생이에요.
            meaning: I am a student.
            cloze: 이에요
    readings:
      - slug: market-day
        title: Market Day
        paragraphs:
          - korean: 사과와 계란을 삽니다.
        dependencies:
          items:
            - food/계란
    """

    write_packs(dir, %{"food.yml" => updated_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    item_deps = Repo.all(from d in ReadingItemDependency, where: d.reading_id == ^reading.id)
    assert Enum.map(item_deps, & &1.item_id) == [egg.id]
    refute apple.id in Enum.map(item_deps, & &1.item_id)

    assert Repo.all(from d in ReadingGrammarDependency, where: d.reading_id == ^reading.id) == []
  end

  @tag :tmp_dir
  test "removes dependency rows when a reading leaves the packs", %{tmp_dir: dir} do
    write_packs(dir, %{"food.yml" => @dependency_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    reading = Repo.get_by!(Reading, slug: "market-day")
    assert Repo.all(from d in ReadingItemDependency, where: d.reading_id == ^reading.id) != []

    # The same deck without the reading: the reading is retired, not deleted.
    pack_without_reading = """
    deck:
      slug: food
      title: Food
      kind: vocab
      position: 1
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
      - korean: 계란
        meaning: egg
    grammar:
      - slug: ieyo
        title: 이에요 / 예요
        pattern: N + 이에요/예요
        explanation: |
          Marking a noun as a statement.
        examples:
          - korean: 학생이에요.
            meaning: I am a student.
            cloze: 이에요
    """

    write_packs(dir, %{"food.yml" => pack_without_reading})
    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.readings == %{created: 0, updated: 0, unchanged: 0, retired: 1}

    retired = Repo.get_by!(Reading, slug: "market-day")
    assert retired.retired

    assert Repo.all(from d in ReadingItemDependency, where: d.reading_id == ^reading.id) == []

    assert Repo.all(from d in ReadingGrammarDependency, where: d.reading_id == ^reading.id) ==
             []
  end

  @tag :tmp_dir
  test "rejects a reading dependency that names no item in any pack", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: food
      title: Food
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
    readings:
      - slug: market-day
        title: Market Day
        paragraphs:
          - korean: 사과를 먹어요.
        dependencies:
          items:
            - 없는_단어
    """

    write_packs(dir, %{"food.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)

    assert ~s[food.yml: reading 1 (market-day): dependency item "없는_단어" is not an item in any pack] in errors
  end

  @tag :tmp_dir
  test "rejects a reading dependency that names no grammar point in any pack", %{
    tmp_dir: dir
  } do
    pack = """
    deck:
      slug: food
      title: Food
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
    readings:
      - slug: market-day
        title: Market Day
        paragraphs:
          - korean: 사과를 먹어요.
        dependencies:
          grammar_points:
            - nonexistent-point
    """

    write_packs(dir, %{"food.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)

    assert ~s[food.yml: reading 1 (market-day): dependency grammar point "nonexistent-point" is not a grammar point in any pack] in errors
  end

  @tag :tmp_dir
  test "rejects reading dependencies of the wrong shape", %{tmp_dir: dir} do
    not_a_map = """
    deck:
      slug: food
      title: Food
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
    readings:
      - slug: market-day
        title: Market Day
        paragraphs:
          - korean: 사과를 먹어요.
        dependencies:
          - 사과
    """

    write_packs(dir, %{"food.yml" => not_a_map})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "food.yml: reading 1 (market-day): dependencies must be a map" in errors

    items_not_a_list = """
    deck:
      slug: food
      title: Food
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
    readings:
      - slug: market-day
        title: Market Day
        paragraphs:
          - korean: 사과를 먹어요.
        dependencies:
          items: 사과
    """

    write_packs(dir, %{"food.yml" => items_not_a_list})
    assert {:error, errors} = Importer.import_dir(dir)

    assert "food.yml: reading 1 (market-day): dependencies items must be a list of text" in errors

    non_text_entry = """
    deck:
      slug: food
      title: Food
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
    readings:
      - slug: market-day
        title: Market Day
        paragraphs:
          - korean: 사과를 먹어요.
        dependencies:
          items:
            - 사과
            - 42
    """

    write_packs(dir, %{"food.yml" => non_text_entry})
    assert {:error, errors} = Importer.import_dir(dir)

    assert "food.yml: reading 1 (market-day): dependencies items must be a list of text" in errors
  end

  @tag :tmp_dir
  test "rejects unknown keys in reading dependencies", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: food
      title: Food
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
    readings:
      - slug: market-day
        title: Market Day
        paragraphs:
          - korean: 사과를 먹어요.
        dependencies:
          items:
            - 사과
          words:
            - 물
    """

    write_packs(dir, %{"food.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "food.yml: reading 1 (market-day): unknown keys words" in errors
  end

  @tag :tmp_dir
  test "resolves a dependency on an item of another deck by its full source key", %{
    tmp_dir: dir
  } do
    other_pack = """
    deck:
      slug: drinks
      title: Drinks
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 커피
        meaning: coffee
    """

    pack = """
    deck:
      slug: food
      title: Food
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
    readings:
      - slug: market-day
        title: Market Day
        paragraphs:
          - korean: 사과를 먹어요.
        dependencies:
          items:
            - drinks/커피
    """

    write_packs(dir, %{"food.yml" => pack, "drinks.yml" => other_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    reading = Repo.get_by!(Reading, slug: "market-day")
    coffee = Repo.get_by!(Item, source_key: "drinks/커피")

    item_ids =
      Repo.all(from d in ReadingItemDependency, where: d.reading_id == ^reading.id)
      |> Enum.map(& &1.item_id)

    assert item_ids == [coffee.id]
  end

  @dialogue_pack """
  deck:
    slug: daily-life
    title: Daily Life
    title_ko: 일상 생활
    kind: vocab
    position: 1
  defaults:
    kind: word
  items:
    - korean: 사과
      meaning: apple
  dialogues:
    - slug: at-the-market
      title: At the Market
      title_ko: 시장에 가서
      speakers:
        minsu:
          name: 민수
          voice: ko-KR-Wavenet-A
        yeseul:
          name: 예슬
          voice: ko-KR-Wavenet-B
      lines:
        - speaker: minsu
          korean: 안녕하세요! 사과를 드릴까요?
          translation: Hello! Shall I offer you an apple?
        - speaker: yeseul
          korean: 네, 주세요.
          english: Yes, please.
  """

  @tag :tmp_dir
  test "imports dialogues with their speakers, voice mappings, and lines", %{tmp_dir: dir} do
    write_packs(dir, %{"daily_life.yml" => @dialogue_pack})

    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.dialogues == %{created: 1, updated: 0, unchanged: 0, retired: 0}

    deck = Repo.get_by!(Deck, slug: "daily-life")
    dialogue = Repo.get_by!(Dialogue, slug: "at-the-market")

    assert dialogue.deck_id == deck.id
    assert dialogue.title == "At the Market"
    assert dialogue.title_ko == "시장에 가서"
    assert dialogue.position == 1

    # The Voice Mapping: each speaker's display name and TTS voice.
    assert dialogue.speakers == %{
             "minsu" => %{"name" => "민수", "voice" => "ko-KR-Wavenet-A"},
             "yeseul" => %{"name" => "예슬", "voice" => "ko-KR-Wavenet-B"}
           }

    # Lines keep their order, speaker, Korean text, and translation; the
    # `english:` key normalizes to `translation` like a reading's does.
    assert dialogue.lines == [
             %{
               "speaker" => "minsu",
               "korean" => "안녕하세요! 사과를 드릴까요?",
               "translation" => "Hello! Shall I offer you an apple?"
             },
             %{
               "speaker" => "yeseul",
               "korean" => "네, 주세요.",
               "translation" => "Yes, please."
             }
           ]
  end

  @tag :tmp_dir
  test "re-importing unchanged dialogues writes nothing", %{tmp_dir: dir} do
    write_packs(dir, %{"daily_life.yml" => @dialogue_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.dialogues == %{created: 0, updated: 0, unchanged: 1, retired: 0}
  end

  @tag :tmp_dir
  test "updates changed dialogues and retires removed ones, keeping their ids", %{tmp_dir: dir} do
    write_packs(dir, %{"daily_life.yml" => @dialogue_pack})
    assert {:ok, _} = Importer.import_dir(dir)
    original = Repo.get_by!(Dialogue, slug: "at-the-market")

    updated_pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    items:
      - korean: 사과
        meaning: apple
    dialogues:
      - slug: at-the-market
        title: My Market Trip
        speakers:
          minsu:
            name: 민수
            voice: ko-KR-Wavenet-A
        lines:
          - speaker: minsu
            korean: 안녕하세요.
    """

    write_packs(dir, %{"daily_life.yml" => updated_pack})
    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.dialogues == %{created: 0, updated: 1, unchanged: 0, retired: 0}

    updated = Repo.get_by!(Dialogue, slug: "at-the-market")
    assert updated.id == original.id
    assert updated.title == "My Market Trip"
    refute updated.retired
  end

  @tag :tmp_dir
  test "rejects duplicate dialogue slugs across different packs", %{tmp_dir: dir} do
    pack1 = """
    deck:
      slug: pack-one
      title: Pack One
      kind: vocab
    dialogues:
      - slug: shared-dialogue
        title: Dialogue One
        speakers:
          minsu:
            name: 민수
            voice: ko-KR-Wavenet-A
        lines:
          - speaker: minsu
            korean: 안녕하세요.
    """

    pack2 = """
    deck:
      slug: pack-two
      title: Pack Two
      kind: vocab
    dialogues:
      - slug: shared-dialogue
        title: Dialogue Two
        speakers:
          minsu:
            name: 민수
            voice: ko-KR-Wavenet-A
        lines:
          - speaker: minsu
            korean: 반갑습니다.
    """

    write_packs(dir, %{"pack1.yml" => pack1, "pack2.yml" => pack2})
    assert {:error, errors} = Importer.import_dir(dir)

    assert ~s[duplicate dialogue slug "shared-dialogue"] in errors
  end

  @tag :tmp_dir
  test "rejects a dialogue without lines", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    dialogues:
      - slug: no-lines
        title: No Lines
        speakers:
          minsu:
            name: 민수
            voice: ko-KR-Wavenet-A
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "daily_life.yml: dialogue 1 (no-lines): needs at least one line" in errors
  end

  @tag :tmp_dir
  test "rejects a dialogue without speakers", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    dialogues:
      - slug: no-speakers
        title: No Speakers
        lines:
          - speaker: minsu
            korean: 안녕하세요.
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)

    assert "daily_life.yml: dialogue 1 (no-speakers): needs a `speakers:` mapping each line's speaker names" in errors
  end

  @tag :tmp_dir
  test "rejects unknown keys in dialogue definition", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    dialogues:
      - slug: valid-slug
        title: Valid Title
        unknown_key: invalid
        speakers:
          minsu:
            name: 민수
            voice: ko-KR-Wavenet-A
        lines:
          - speaker: minsu
            korean: 안녕하세요.
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "daily_life.yml: dialogue 1 (valid-slug): unknown keys unknown_key" in errors
  end

  @tag :tmp_dir
  test "rejects a line whose speaker is not declared in speakers", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    dialogues:
      - slug: undeclared
        title: Undeclared
        speakers:
          minsu:
            name: 민수
            voice: ko-KR-Wavenet-A
        lines:
          - speaker: minsu
            korean: 안녕하세요.
          - speaker: yeseul
            korean: 반갑습니다.
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)

    assert "daily_life.yml: dialogue 1 (undeclared): lines speaker \"yeseul\" is not declared in speakers" in errors
  end

  @tag :tmp_dir
  test "rejects a speaker without a name or voice", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    dialogues:
      - slug: voiceless
        title: Voiceless
        speakers:
          minsu:
            name: 민수
        lines:
          - speaker: minsu
            korean: 안녕하세요.
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)

    assert "daily_life.yml: dialogue 1 (voiceless): speakers each speaker must be a map with non-empty `name` and `voice`" in errors
  end

  @tag :tmp_dir
  test "rejects a pack when dialogues is not a list", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: daily-life
      title: Daily Life
      kind: vocab
    dialogues: "not-a-list"
    """

    write_packs(dir, %{"daily_life.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)
    assert "daily_life.yml: `dialogues` must be a list" in errors
  end

  @dialogue_dependency_pack """
  deck:
    slug: food
    title: Food
    kind: vocab
    position: 1
  defaults:
    kind: word
  items:
    - korean: 사과
      meaning: apple
    - korean: 계란
      meaning: egg
  grammar:
    - slug: ieyo
      title: 이에요 / 예요
      pattern: N + 이에요/예요
      explanation: |
        Marking a noun as a statement.
      examples:
        - korean: 학생이에요.
          meaning: I am a student.
          cloze: 이에요
  dialogues:
    - slug: buying-eggs
      title: Buying Eggs
      speakers:
        minsu:
          name: 민수
          voice: ko-KR-Wavenet-A
      lines:
        - speaker: minsu
          korean: 사과와 계란을 주세요.
      dependencies:
        items:
          - 사과
          - food/계란
        grammar_points:
          - ieyo
  """

  @tag :tmp_dir
  test "imports dialogue dependencies, resolving item and grammar references", %{
    tmp_dir: dir
  } do
    write_packs(dir, %{"food.yml" => @dialogue_dependency_pack})

    assert {:ok, _stats} = Importer.import_dir(dir)

    dialogue = Repo.get_by!(Dialogue, slug: "buying-eggs")
    apple = Repo.get_by!(Item, source_key: "food/사과")
    egg = Repo.get_by!(Item, source_key: "food/계란")
    point = Repo.get_by!(GrammarPoint, slug: "ieyo")

    item_deps =
      Repo.all(
        from d in DialogueItemDependency,
          where: d.dialogue_id == ^dialogue.id,
          order_by: [asc: d.item_id]
      )

    assert item_deps |> Enum.map(& &1.item_id) |> Enum.sort() == Enum.sort([apple.id, egg.id])

    grammar_deps =
      Repo.all(from d in DialogueGrammarDependency, where: d.dialogue_id == ^dialogue.id)

    assert Enum.map(grammar_deps, & &1.grammar_point_id) == [point.id]
  end

  @tag :tmp_dir
  test "syncs dialogue dependencies when the pack changes", %{tmp_dir: dir} do
    write_packs(dir, %{"food.yml" => @dialogue_dependency_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    dialogue = Repo.get_by!(Dialogue, slug: "buying-eggs")
    apple = Repo.get_by!(Item, source_key: "food/사과")
    egg = Repo.get_by!(Item, source_key: "food/계란")

    # 사과 drops out, 계란 stays, and the grammar dependency is removed.
    updated_pack = """
    deck:
      slug: food
      title: Food
      kind: vocab
      position: 1
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
      - korean: 계란
        meaning: egg
    grammar:
      - slug: ieyo
        title: 이에요 / 예요
        pattern: N + 이에요/예요
        explanation: |
          Marking a noun as a statement.
        examples:
          - korean: 학생이에요.
            meaning: I am a student.
            cloze: 이에요
    dialogues:
      - slug: buying-eggs
        title: Buying Eggs
        speakers:
          minsu:
            name: 민수
            voice: ko-KR-Wavenet-A
        lines:
          - speaker: minsu
            korean: 사과와 계란을 주세요.
        dependencies:
          items:
            - food/계란
    """

    write_packs(dir, %{"food.yml" => updated_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    item_deps = Repo.all(from d in DialogueItemDependency, where: d.dialogue_id == ^dialogue.id)
    assert Enum.map(item_deps, & &1.item_id) == [egg.id]
    refute apple.id in Enum.map(item_deps, & &1.item_id)

    assert Repo.all(from d in DialogueGrammarDependency, where: d.dialogue_id == ^dialogue.id) ==
             []
  end

  @tag :tmp_dir
  test "removes dependency rows when a dialogue leaves the packs", %{tmp_dir: dir} do
    write_packs(dir, %{"food.yml" => @dialogue_dependency_pack})
    assert {:ok, _} = Importer.import_dir(dir)

    dialogue = Repo.get_by!(Dialogue, slug: "buying-eggs")

    assert Repo.all(from d in DialogueItemDependency, where: d.dialogue_id == ^dialogue.id) != []

    # The same deck without the dialogue: it is retired, not deleted.
    pack_without_dialogue = """
    deck:
      slug: food
      title: Food
      kind: vocab
      position: 1
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
      - korean: 계란
        meaning: egg
    grammar:
      - slug: ieyo
        title: 이에요 / 예요
        pattern: N + 이에요/예요
        explanation: |
          Marking a noun as a statement.
        examples:
          - korean: 학생이에요.
            meaning: I am a student.
            cloze: 이에요
    """

    write_packs(dir, %{"food.yml" => pack_without_dialogue})
    assert {:ok, stats} = Importer.import_dir(dir)
    assert stats.dialogues == %{created: 0, updated: 0, unchanged: 0, retired: 1}

    retired = Repo.get_by!(Dialogue, slug: "buying-eggs")
    assert retired.retired

    assert Repo.all(from d in DialogueItemDependency, where: d.dialogue_id == ^dialogue.id) == []

    assert Repo.all(from d in DialogueGrammarDependency, where: d.dialogue_id == ^dialogue.id) ==
             []
  end

  @tag :tmp_dir
  test "rejects a dialogue dependency that names nothing in any pack", %{tmp_dir: dir} do
    pack = """
    deck:
      slug: food
      title: Food
      kind: vocab
    defaults:
      kind: word
    items:
      - korean: 사과
        meaning: apple
    dialogues:
      - slug: buying-eggs
        title: Buying Eggs
        speakers:
          minsu:
            name: 민수
            voice: ko-KR-Wavenet-A
        lines:
          - speaker: minsu
            korean: 사과를 주세요.
        dependencies:
          items:
            - 없는_단어
    """

    write_packs(dir, %{"food.yml" => pack})
    assert {:error, errors} = Importer.import_dir(dir)

    assert ~s[food.yml: dialogue 1 (buying-eggs): dependency item "없는_단어" is not an item in any pack] in errors
  end
end
