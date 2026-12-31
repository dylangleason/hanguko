defmodule Hanguko.Progress.ReadingCompletion do
  @moduledoc """
  A reading completion record tracking when a learner finished a reading.

  This tracks which readings a user has marked as complete. Completion is
  stored on its own and has no effect on SRS scheduling or the study queue:
  completed readings remain fully readable.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "reading_completions" do
    belongs_to :user, Hanguko.Accounts.User
    belongs_to :reading, Hanguko.Content.Reading
    field :completed_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changes a reading completion's `completed_at` timestamp.

  `user_id` and `reading_id` are set explicitly on the struct by the caller,
  not cast from user input.
  """
  def changeset(reading_completion, attrs) do
    reading_completion
    |> cast(attrs, [:completed_at])
    |> validate_required([:user_id, :reading_id, :completed_at])
    |> unique_constraint([:user_id, :reading_id],
      name: :reading_completions_user_id_reading_id
    )
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:reading_id)
  end
end
