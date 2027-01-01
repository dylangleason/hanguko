defmodule Hanguko.Content.DialogueGrammarDependency do
  @moduledoc """
  One grammar point a dialogue requires before it unlocks.

  A dialogue is locked until every grammar point it depends on is in the
  learner's **Learned State** (see `Hanguko.Progress`): a `grammar_progress`
  row exists for it. The junction row is written only by
  `Hanguko.Content.Importer`, from the dialogue's `dependencies:` in its pack,
  and the foreign keys restrict, so a grammar point a dialogue depends on can
  never be deleted out from under it.
  """
  use Ecto.Schema

  schema "dialogue_grammar_dependencies" do
    belongs_to :dialogue, Hanguko.Content.Dialogue
    belongs_to :grammar_point, Hanguko.Content.GrammarPoint

    timestamps(type: :utc_datetime)
  end
end
