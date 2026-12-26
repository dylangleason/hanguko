# 1. Reading Comprehension Module

Date: 2026-12-26

## Status

Accepted

## Context

We are introducing a feature to improve reading comprehension and verbal skills through Dialogues and Readings. This material exercises the grammar and vocabulary the user has already learned via SRS.

The curriculum currently models flashcard material via the `items` table and lessons via `grammar_points`. Dialogues require sequential lines with speaker mapping and per-line audio, while readings require paragraphs. We need a way to model this complex content, link it to the existing curriculum, and gate access based on the user's SRS progress.

## Decision

We will explicitly separate Comprehension content from SRS flashcard items.

1. **Curriculum Tables**: We will introduce new top-level tables (`dialogues`, `readings`) rather than overloading the `items` table's JSON metadata. These entities will belong to a `Deck`.
2. **Dynamic Unlocking**: Access to a dialogue or reading is dynamically unlocked. The content YAML explicitly lists its dependencies (`items` and `grammar_points`). A dependency is considered met (the "Learned State") when the grammar point is marked learned or when the vocabulary card enters the `review` state.
3. **Database Integrity**: Dependencies are stored in many-to-many junction tables (e.g., `dialogue_dependencies`) to leverage Postgres referential integrity (`on_delete: :restrict`), preventing the accidental deletion of required curriculum.
4. **Completion Tracking**: We will use a simple `completed_at` timestamp table for user progress. Comprehension material is not subject to SRS scheduling; once completed, it remains available.
5. **Context Boundaries**: We will respect the existing architectural split. Curriculum tables (`dialogues`, `readings`, dependencies) will live in `Hanguko.Content`. User progress (`dialogue_completions`, `reading_completions`) will live in `Hanguko.Progress`.
6. **Audio Generation & UI Sync**: Dialogue audio is generated per-line. Speaker-to-voice mappings are declared explicitly in the content YAML. The UI will support both targeted per-line playback and an auto-advancing "Play All" mode that highlights lines as they are spoken.
7. **UI Integration**: Unlocked material will be surfaced in a dedicated "Ready to Read" section on the main Dashboard and on individual Deck pages, keeping it distinct from the timed SRS queue.

## Consequences

* **Importer Complexity**: The `Hanguko.Content.Importer` must be updated to parse the new YAML structures and populate the new curriculum and dependency junction tables.
* **Audio Pipeline Alignment**: Generating audio per-line cleanly fits the existing `Hanguko.Audio.Batch` pipeline, as each line can be treated as a discrete text snippet.
* **Query Performance**: Using junction tables makes the dynamic unlocking queries straightforward and easy to index, avoiding complex JSON array intersection queries on the critical path.
