defmodule Hanguko.Content.ReadingGrammarDependency do
  @moduledoc """
  One grammar point a reading requires before it unlocks.

  A reading is locked until every grammar point it depends on is in the
  learner's **Learned State** (see `Hanguko.Progress`): a `grammar_progress`
  row exists for it. The junction row is written only by
  `Hanguko.Content.Importer`, from the reading's `dependencies:` in its pack,
  and the foreign keys restrict, so a grammar point a reading depends on can
  never be deleted out from under it.
  """
  use Ecto.Schema

  schema "reading_grammar_dependencies" do
    belongs_to :reading, Hanguko.Content.Reading
    belongs_to :grammar_point, Hanguko.Content.GrammarPoint

    timestamps(type: :utc_datetime)
  end
end
