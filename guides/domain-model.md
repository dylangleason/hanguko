# Domain model

Nineteen tables in two halves — the curriculum, loaded from `priv/content`, and
the per-user progress built on top of it — plus `audio_clips`, which belongs to
neither. All primary keys are `bigserial`, and all timestamps are
`utc_datetime` (second precision).

```mermaid
erDiagram
  users ||--o| study_settings : "configures"
  users ||--o{ deck_enrollments : "studies"
  users ||--o{ grammar_progress : "has learned"
  users ||--o{ reading_completions : "completes"
  users ||--o{ dialogue_completions : "completes"
  users ||--o{ cards : "owns"
  users ||--o{ review_logs : "rates"
  users ||--o{ users_tokens : "authenticates"
  decks ||--o{ items : "contains"
  decks ||--o{ grammar_points : "teaches"
  decks ||--o{ readings : "includes"
  decks ||--o{ dialogues : "includes"
  decks ||--o{ deck_enrollments : "chosen by"
  grammar_points ||--o{ items : "demonstrated by"
  grammar_points ||--o{ grammar_progress : "marked learned"
  grammar_points ||--o{ reading_grammar_dependencies : "needed by"
  grammar_points ||--o{ dialogue_grammar_dependencies : "needed by"
  readings ||--o{ reading_completions : "completed by"
  readings ||--o{ reading_item_dependencies : "requires"
  readings ||--o{ reading_grammar_dependencies : "requires"
  dialogues ||--o{ dialogue_completions : "completed by"
  dialogues ||--o{ dialogue_item_dependencies : "requires"
  dialogues ||--o{ dialogue_grammar_dependencies : "requires"
  items ||--o{ reading_item_dependencies : "needed by"
  items ||--o{ dialogue_item_dependencies : "needed by"
  items ||--o{ cards : "generates"
  cards ||--o{ review_logs : "logs"
  users |o--o{ audio_clips : "asked for"
```

## Curriculum

These tables are written only by `mix hanguko.content.import`. Rows are never
deleted: content that leaves the packs is marked `retired`, so cards and
review history that point at it stay valid.

### `decks`

A themed collection: "Basic consonants", "Food", "Sentence basics".

| Column | Notes |
| --- | --- |
| `slug` | Unique. Stable identity, and what `/study?deck=…` takes. |
| `title`, `title_ko` | English and Korean names; the Korean one is optional. |
| `kind` | `hangeul`, `vocab`, `phrases`, `sentences`. Also the first sort key of the curriculum. |
| `level`, `position` | Order within a kind. |
| `description` | Shown while browsing. |
| `retired` | Left the packs. |

### `items`

One thing to learn: a letter, a word, a phrase, or an example sentence.

| Column | Notes |
| --- | --- |
| `deck_id` | `on_delete: :restrict` — a deck with items can't be dropped. |
| `source_key` | Unique, `"<deck-slug>/<key>"`. The importer's identity for the row, so an item's text can be corrected without orphaning cards. |
| `kind` | `jamo`, `syllable`, `word`, `phrase`, `sentence`. Decides which card templates exist. |
| `korean` | Required to contain Hangul. |
| `meaning` | Alternative answers separated by `;`. |
| `romanization`, `part_of_speech`, `hint`, `notes` | Optional teaching aids. |
| `tags` | `text[]`, defaults to `{}`. |
| `metadata` | `jsonb`. Letters: `name`, `example_syllable`, `example_word`. Phrases: `politeness`, and optionally `context` (when you'd say it), `literal`, `variant_of`. |
| `grammar_point_id` | Set on example sentences; `on_delete: :restrict`. |
| `cloze` | The part of `korean` blanked out when studied. |
| `position` | Teaching order within the deck. |
| `retired` | Left the packs. |

**Invariant:** if `cloze` is present it appears in `korean` **exactly once**.
Twice would leave it ambiguous which occurrence the blank stands for, so the
changeset rejects it. An empty `cloze:` in a pack means "none".

### `grammar_points`

One pattern taught as a lesson — `-아요/어요`, `-(으)ㄹ 거예요`.

| Column | Notes |
| --- | --- |
| `slug` | Unique identity. |
| `title`, `pattern`, `summary` | What the lesson is called and the shape it takes. |
| `explanation` | Markdown, rendered with raw HTML dropped. |
| `formation` | `jsonb` list of `{when, form, example, batchim}` rows. `batchim` marks the rows chosen by whether a word ends in a consonant. |
| `deck_id` | The deck its example sentences live in, which also places it in the curriculum. |
| `level`, `position` | Default to the deck's level and file order; a pack may set either. |
| `retired` | Left the packs. |

### `readings`

Readings designed for reading comprehension, consisting of paragraphs and belonging to a Deck.

| Column | Notes |
| --- | --- |
| `slug` | Unique identity. |
| `title`, `title_ko` | English and Korean titles. |
| `paragraphs` | `jsonb` list of maps, each with `korean` and optional `translation`. |
| `deck_id` | `on_delete: :restrict` — the deck the reading belongs to. |
| `level`, `position` | Default to the deck's level and file order; a pack may set either. |
| `retired` | Left the packs. |

**Invariant:** every paragraph must contain non-empty `korean` text.
An empty paragraph list or a paragraph with blank `korean` text is rejected by
the changeset.

### `reading_item_dependencies` and `reading_grammar_dependencies`

What a reading requires before it unlocks: one row per declared vocabulary
item or grammar point. The importer writes them, from the reading's
`dependencies:` in its pack, and re-importing syncs them to what the pack
declares; a reading that leaves the packs takes its rows with it. Both
foreign keys are `on_delete: :restrict`, so curriculum a reading depends on
can't be deleted out from under it.

Whether a declared dependency counts as met is the learner's business, not
the table's — the Learned State check lives in `Hanguko.Progress`.

### `dialogues`

A dialogue designed for reading and listening comprehension: a sequenced
conversation between multiple speakers, belonging to a deck.

| Column | Notes |
| --- | --- |
| `slug` | Unique identity. |
| `title`, `title_ko` | English and Korean titles. |
| `lines` | `jsonb` ordered list of maps, each with `speaker`, `korean`, and an optional `translation`. |
| `speakers` | `jsonb` Voice Mapping: speaker id to `%{"name", "voice"}` — the display name and the text-to-speech voice the speaker's lines are generated with. |
| `deck_id` | `on_delete: :restrict` — the deck the dialogue belongs to. |
| `level`, `position` | Default to the deck's level and file order; a pack may set either. |
| `retired` | Left the packs. |

**Invariants:** the speaker-declaration invariants — stated and enforced by
`Hanguko.Content.Dialogue`'s changeset — are what give batch audio generation
a voice to speak each line with.

### `dialogue_item_dependencies` and `dialogue_grammar_dependencies`

What a dialogue requires before it unlocks — the same shape as the readings'
junction tables, written and synced by the importer the same way.

### `dialogue_completions`

`(user_id, dialogue_id, completed_at)`, unique on the pair, exactly like
`reading_completions`. What a completion means for the learner — and that it
is independent of SRS scheduling — is `Hanguko.Progress`'s rule, stated in
its moduledoc.

## Progress

Per user, written as they study. Every foreign key to `users` cascades on
delete, so removing an account removes everything it owns.

### `deck_enrollments`

The decks a learner has chosen. New cards come only from these. Unique on
`(user_id, deck_id)`; un-enrolling deletes the row but keeps the cards, which
resume if they enrol again.

### `grammar_progress`

`(user_id, grammar_point_id, learned_at)`, unique on the pair. Marking a
lesson learned unlocks its sentences; un-marking takes them back out of the
queue without touching their history.

### `reading_completions`

`(user_id, reading_id, completed_at)`, unique on the pair. Marking a reading
complete records when the learner finished it; removing the completion deletes
the row. Completion is independent of SRS scheduling and the study queue, and
completed readings remain readable.

### `study_settings`

One row per user, created on first save; a learner with no row gets the
defaults.

| Column | Default | Notes |
| --- | --- | --- |
| `daily_new_limit` | 10 | Shared by all enrolled decks, which take turns filling it. |
| `daily_review_limit` | 200 | Reviews are taken oldest first. |
| `desired_retention` | 0.9 | Passed to FSRS; 0.7–0.97. |
| `timezone` | `nil` | IANA name; `nil` means use the browser's, detected on connect. |
| `day_rollover_hour` | 4 | When a study day starts. |
| `show_romanization` | `true` | |
| `tts_rate` | 0.9 | Speech speed. |
| `typed_answers` | `false` | Recall cards ask for the Korean to be typed and checked before the answer is shown. The learner still rates the card. |

### `cards`

One study direction of one item, with its FSRS memory state. Unique on
`(user_id, item_id, template)`.

| Column | Notes |
| --- | --- |
| `item_id` | `on_delete: :restrict` — studied content stays put. |
| `template` | `recognition` (Korean → meaning), `recall` (meaning → Korean), `cloze` (fill the gap). |
| `state` | `learning`, `review`, `relearning`. |
| `step` | Position in the learning steps (1m, 10m). |
| `stability`, `difficulty` | The FSRS memory state the next interval comes from. |
| `due`, `last_review_at` | Scheduling clock. |
| `reps`, `lapses` | Total reviews, and times a review card was rated Again. Eight lapses make a card a leech. |
| `suspended` | Out of the queue without losing history. Set by hand in the card browser, or automatically once a card becomes a leech. |
| `introduced_at` | First seen; the daily new-card count counts these within the study day. |

**There is no `new` state.** A new card is one with no row yet: the row is
written the first time the card is rated. Enrolling in a deck costs nothing
until it is studied.

Which templates an item has:

| Item kind | Templates |
| --- | --- |
| `jamo` | `recognition` |
| `word`, `phrase` | `recognition`, then `recall` from the next day |
| `sentence` with a `cloze` | `cloze` |
| anything else | none |

### `review_logs`

One rating, with the card's state on both sides of it. Indexed on
`(user_id, reviewed_at)` and `(card_id)`.

| Column | Notes |
| --- | --- |
| `rating` | 1 Again, 2 Hard, 3 Good, 4 Easy. |
| `reviewed_at` | Drives "reviewed today", the daily review limit, and later, statistics. |
| `duration_ms` | Time spent on the card, capped at 60s. |
| `elapsed_days`, `scheduled_seconds` | Interval in, interval out. |
| `state_before`, `step_before`, `stability_before`, `difficulty_before`, `due_before`, `last_review_before` | The card as it was. |
| `state_after`, `stability_after`, `difficulty_after` | The result. |

The before-half is what makes undo exact. A `nil` `state_before` means the
card was new, so undoing deletes the card rather than restoring it. The
after-half is kept for retention statistics and for optimizing FSRS
parameters against real review history later.

### `users`, `users_tokens`

Generated by `phx.gen.auth`, unchanged. Email is `citext` and unique;
`hashed_password` is null for accounts that only ever use magic links;
`users_tokens` holds session, log-in and change-email tokens, unique on
`(context, token)`.

## Audio

### `audio_clips`

One synthesized recording, shared by every user. Unique on `(key)`, indexed on
`(source, inserted_at)` for the monthly budget query and on `(requested_by_id)`.

| Column | Notes |
| --- | --- |
| `key` | `sha256(provider \| voice \| canonical text)`, lowercase hex. See `Hanguko.Audio.clip_key/2`. |
| `text` | The canonical text that was sent to the provider, not the text a caller asked with. |
| `provider`, `voice` | The provider's `name/0` and the voice name, both part of the key. |
| `storage_path` | Sharded from the key, e.g. `4f/2a/4f2ab1….mp3`. Relative to the storage root, so moving the directory needs no migration. |
| `content_type`, `byte_size` | What was written. The path's extension follows the content type. |
| `characters` | Length of the canonical text, which is what the provider bills and the monthly budget sums. |
| `source` | `batch` or `on_demand`. Only `on_demand` counts against the budget. |
| `requested_by_id` | Who triggered an on-demand synthesis, for abuse tracking. `nil` for batch. `nilify_all`, so deleting a user keeps the clip. |

The table has no foreign key to `items`, and items have no `audio_path`. A clip
is addressed by what it says, so pre-generated curriculum audio and text
invented in the browser share one cache, and editing an item's text points it
at a different clip with nothing to keep in sync.

Dialogue lines are addressed the same way, with one addition: each line is
synthesized in the voice its speaker's Voice Mapping declares, not the
configured default voice, so a dialogue line's clip is keyed by that voice and
a clip under another voice is another clip. `mix hanguko.audio.generate`
pre-renders them with `Hanguko.Content.dialogue_speech_entries/0`.

## Rules worth keeping in mind

* **Content is retired, never deleted.** The importer only retires content
  rows; nothing in the app deletes them. Where the database backs that up,
  it is with `restrict` — the dependency junctions keep a material's gate
  from being deleted out from under it, `cards` keeps an item out, and
  material keeps its deck out. The exception is the per-user records that
  only reference content — `grammar_progress`, the completions, the
  enrollments — which cascade: a hard delete of content would take its
  learner rows with it, but no path in the app hard-deletes content.
* **A reading or dialogue unlocks when its dependencies are learned.** What
  counts as learned, and that a completion outlives a regression, are
  `Hanguko.Progress`'s rules — its moduledoc states them, and the
  evaluation lives there.
* **Cards appear on first review**, so counts of "new" are computed from the
  absence of rows, not from a status column.
* **An item is studied at most once a day.** The queue buries the sibling
  templates of anything already seen.
* **A reading completion is not SRS scheduling.** It is one row per learner
  and reading or dialogue, with no interval or queue state; completing
  comprehension material creates no cards or review logs and leaves it
  readable.
* **Example sentences depend on grammar progress** every time the queue is
  built, not only when the card is created.
* **A study day is per user**, from `timezone` and `day_rollover_hour`, so
  "today" is a different UTC window for different people.
* **A leech is set aside, never deleted.** Eight lapses suspend a card, and
  it stays flagged as a leech afterwards because that is read from `lapses`
  rather than stored; resetting it in the card browser is what clears the
  count.
* **Resetting a card keeps its row**, so its reviews stay valid. It is the
  one way a card can have reviews behind it and no `last_review_at`.
* **A clip is addressed by its content, so a row is never updated.** Changing
  the configured voice doesn't invalidate anything; it makes every text a miss,
  and `mix hanguko.audio.generate` buys the lot again. The one exception is
  `--verify`, which rewrites a row whose file has gone missing from storage.
* **A phrase deck is a situation.** Every phrase has a `politeness` of
  `formal`, `polite` or `casual`, and a `variant_of` names a different item
  in the same deck, by its full `source_key`, from one side of the pair only. The importer rejects either
  rule being broken.
