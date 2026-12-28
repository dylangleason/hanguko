defmodule Hanguko.Progress.ReadingCompletion do
  @moduledoc """
  Records that a user has finished studying a reading.

  Unlike vocabulary cards, comprehension readings are not subject to spaced repetition
  scheduling; once completed, they remain permanently available for review.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "reading_completions" do
    field :completed_at, :utc_datetime

    belongs_to :user, Hanguko.Accounts.User
    belongs_to :reading, Hanguko.Content.Reading

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(completion, attrs) do
    completion
    |> cast(attrs, [:completed_at])
    |> validate_required([:completed_at])
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:reading_id)
    |> unique_constraint([:user_id, :reading_id])
  end
end
