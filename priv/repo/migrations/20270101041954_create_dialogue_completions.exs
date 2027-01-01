defmodule Hanguko.Repo.Migrations.CreateDialogueCompletions do
  use Ecto.Migration

  def change do
    create table(:dialogue_completions) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :dialogue_id, references(:dialogues, on_delete: :delete_all), null: false
      add :completed_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dialogue_completions, [:user_id, :dialogue_id],
             name: :dialogue_completions_user_id_dialogue_id
           )

    create index(:dialogue_completions, [:user_id])
    create index(:dialogue_completions, [:dialogue_id])
  end
end
