defmodule Hanguko.Progress.DialogueCompletion do
  @moduledoc """
  A dialogue completion record tracking when a learner finished a dialogue.

  This tracks which dialogues a user has marked as complete. Completion is
  stored on its own and has no effect on SRS scheduling or the study queue:
  completed dialogues remain fully readable and replayable.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "dialogue_completions" do
    belongs_to :user, Hanguko.Accounts.User
    belongs_to :dialogue, Hanguko.Content.Dialogue
    field :completed_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changes a dialogue completion's `completed_at` timestamp.

  `user_id` and `dialogue_id` are set explicitly on the struct by the caller,
  not cast from user input.
  """
  def changeset(dialogue_completion, attrs) do
    dialogue_completion
    |> cast(attrs, [:completed_at])
    |> validate_required([:user_id, :dialogue_id, :completed_at])
    |> unique_constraint([:user_id, :dialogue_id],
      name: :dialogue_completions_user_id_dialogue_id
    )
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:dialogue_id)
  end
end
