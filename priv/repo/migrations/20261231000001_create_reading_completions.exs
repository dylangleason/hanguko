defmodule Hanguko.Repo.Migrations.CreateReadingCompletions do
  use Ecto.Migration

  def change do
    create table(:reading_completions) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :reading_id, references(:readings, on_delete: :delete_all), null: false
      add :completed_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:reading_completions, [:user_id, :reading_id],
             name: :reading_completions_user_id_reading_id
           )

    create index(:reading_completions, [:user_id])
    create index(:reading_completions, [:reading_id])
  end
end
