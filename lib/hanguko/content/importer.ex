defmodule Hanguko.Content.Importer do
  @moduledoc """
  Loads curated content packs (YAML) into the database.

  Each `*.yml` file under the content directory describes one deck:

      deck:
        slug: food
        title: Food
        title_ko: 음식
        kind: vocab
        level: 1
        position: 3
        description: Everyday food and drink.
      defaults:           # optional, merged into every item
        kind: word
        part_of_speech: noun
      items:
        - korean: 사과
          romanization: sagwa
          meaning: apple
        - key: bae-pear   # explicit key, for homographs or to keep an
          korean: 배       # item's identity when fixing a typo in `korean`
          meaning: pear

  A pack may also teach grammar. Each point's `examples` become sentence
  items in the pack's deck, tied to the point and blanked at `cloze`:

      grammar:
        - slug: ieyo
          title: 이에요 / 예요
          pattern: N + 이에요/예요
          explanation: |
            Markdown explaining when to use it.
          formation:
            - when: after a consonant
              form: 이에요
              example: 학생이에요
          examples:
            - korean: 저는 학생이에요.
              meaning: I am a student.
              cloze: 이에요

  A `phrases` pack is one situation. Its phrases say how polite they are,
  and may point at the same phrase at another speech level, which must be
  another item in the same pack:

      items:
        - korean: 잘 지냈어요?
          meaning: how have you been?
          metadata:
            politeness: polite     # formal | polite | casual
            context: Meeting someone you haven't seen for a while.
            literal: Did you live well?
        - korean: 잘 지냈어?
          meaning: how have you been?
          metadata:
            politeness: casual
            variant_of: 잘 지냈어요?   # stored as "<deck slug>/잘 지냈어요?"

  A pack may also include readings for reading comprehension practice. Each
  reading belongs to the deck and consists of sequential paragraphs:

      readings:
        - slug: market-day
          title: Market Day
          title_ko: 장날
          level: 1          # optional, defaults to deck level
          position: 1       # optional, defaults to file order
          paragraphs:
            - korean: 오늘 저는 시장에 갑니다.
              translation: Today I go to the market.   # optional (also accepts `english:`)
            - 집에서 맛있는 음식을 요리합니다.            # shorthand string for korean-only paragraphs

  A reading may declare what must be learned before it unlocks, as
  `dependencies:` (the same shape a dialogue's takes):

          dependencies:
            items:                # vocabulary items, by key
              - 사과               # a bare key names an item of this deck
              - food/계란          # a slashed reference is the item's full source key,
                                  # so it can name an item of any deck
            grammar_points:       # grammar point slugs, from any pack
              - ieyo

  A pack may also include dialogues: sequenced conversations between named
  speakers, each line spoken by its speaker's voice persona:

      dialogues:
        - slug: at-the-market
          title: At the Market
          title_ko: 시장에 가서
          speakers:                 # the Voice Mapping: speaker id to name and voice
            minsu:
              name: 민수
              voice: ko-KR-Wavenet-A
            yeseul:
              name: 예슬
              voice: ko-KR-Wavenet-B
          lines:
            - speaker: minsu        # must name a speaker declared above
              korean: 안녕하세요! 무엇을 드릴까요?
              translation: Hello! What would you like?   # optional (also accepts `english:`)
            - speaker: yeseul
              korean: 사과 한 킬로 주세요.

  Every line's speaker must be declared in `speakers`, and every speaker
  declares the text-to-speech `voice` their lines are generated with, so
  `mix hanguko.audio.generate` speaks each line in the right persona.

  A dialogue may declare what must be learned before it unlocks, as
  `dependencies:`.

  Every declared dependency must resolve against the packs being imported —
  a reference that names nothing is rejected at import time, not left to lock
  the dialogue or reading forever at runtime. Resolved dependencies are stored
  as junction rows (`dialogue_item_dependencies`,
  `dialogue_grammar_dependencies`, `reading_item_dependencies`,
  `reading_grammar_dependencies`) whose foreign keys restrict, so curriculum a
  dialogue or reading depends on can't be deleted out from under it.
  Re-importing syncs the rows to what the packs declare, and the rows of a
  dialogue or reading that leaves the packs are removed with it.

  An item's identity is `"<deck slug>/<key>"`, where `key` defaults to its
  Korean text. Its position is its order in the file, examples last.

  Importing is idempotent and non-destructive:

    * every pack is validated before anything is written;
    * rows whose content did not change are left untouched;
    * decks, items, grammar points, readings, and dialogues that disappeared
      from the packs are marked `retired` instead of being deleted, so users'
      review history survives.

  The import pipeline runs in four passes:

    1. `Hanguko.Content.Importer.Loader` loads and parses YAML files from disk.
    2. `Hanguko.Content.Importer.Validator` checks pack shapes, keys, and variant links.
    3. `Hanguko.Content.Importer.Planner` diffs packs against existing database rows and builds changesets.
    4. `Hanguko.Content.Importer.Applier` saves changes and retires missing rows in a single transaction.
  """

  alias Hanguko.Repo
  alias Hanguko.Content.Queries
  alias Hanguko.Content.Importer.{Applier, Loader, Planner, Validator}

  @doc "The directory holding the app's content packs."
  def default_path, do: Application.app_dir(:hanguko, "priv/content")

  @doc """
  Imports every `*.yml` pack under `path` (recursively).

  Returns `{:ok, %{decks: stats, items: stats, grammar_points: stats, readings: stats, dialogues: stats}}`
  where each `stats` map counts `:created`, `:updated`, `:unchanged` and
  `:retired` rows, or `{:error, messages}` with human-readable messages naming
  the offending file and item. Nothing is written when there are errors.
  """
  def import_dir(path \\ default_path()) do
    with {:ok, raw_packs} <- Loader.load_dir(path),
         {:ok, packs} <- Validator.validate(raw_packs),
         existing <- load_existing(),
         {:ok, plan} <- Planner.plan(packs, existing) do
      Applier.apply_plan(plan)
    end
  end

  defp load_existing do
    %{
      decks: Queries.all_decks() |> Repo.all() |> Map.new(&{&1.slug, &1}),
      items: Queries.all_items() |> Repo.all() |> Map.new(&{&1.source_key, &1}),
      grammar_points: Queries.all_grammar_points() |> Repo.all() |> Map.new(&{&1.slug, &1}),
      readings: Queries.all_readings() |> Repo.all() |> Map.new(&{&1.slug, &1}),
      dialogues: Queries.all_dialogues() |> Repo.all() |> Map.new(&{&1.slug, &1})
    }
  end
end
