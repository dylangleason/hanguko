# Hanguko

A web application for learning Korean using spaced repetition and structured curriculum.

## Language

**Comprehension material**:
The umbrella term for **Readings** and **Dialogues**: curriculum studied for comprehension rather than memorized as vocabulary. Each carries **Dependencies** that gate it and a **Completion** that records finishing it.

**Dialogue**:
A sequenced conversation between multiple speakers used for reading and listening comprehension, belonging to a **Deck**. It consists of individual lines, each with its own pre-generated audio clip and speaker **Voice Mapping**.
_Avoid_: Conversation, script

**Reading**:
A short text excerpt or story designed for reading comprehension, consisting of paragraphs and belonging to a **Deck**.
_Avoid_: Excerpt, passage, story

**Learned State**:
The progression threshold a user must reach for specific vocabulary or grammar before dependent **Dialogues** and **Readings** are unlocked. For grammar, this is the existence of a `grammar_progress` row; for vocabulary (`cards`), a card of the item in the `review` or `relearning` state — cards still in the initial `learning` steps have not got there yet.

**Dependency**:
The explicit vocabulary (`items`) and `grammar_points` that a **Dialogue** or **Reading** requires the user to have in the **Learned State** before it becomes available.
_Avoid_: Prerequisite, requirement

**Voice Mapping**:
The explicit assignment of a specific text-to-speech voice to a named speaker within a **Dialogue**, ensuring consistent audio generation per line.

**Completion**:
A timestamp tracking when a user finishes studying a **Dialogue** or **Reading**. Unlike vocabulary cards, comprehension material is not subject to spaced repetition scheduling; once completed, it remains permanently available.
