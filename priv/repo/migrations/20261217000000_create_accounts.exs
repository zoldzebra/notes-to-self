defmodule NotesToSelf.Repo.Migrations.CreateAccounts do
  use Ecto.Migration

  def change do
    create table(:users) do
      add :username, :string, null: false, size: 32
      add :password_hash, :string, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, ["lower(username)"], name: :users_username_ci_index)

    create table(:user_tokens) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false
      add :inserted_at, :utc_datetime, null: false
    end

    create unique_index(:user_tokens, [:token_hash])
    create index(:user_tokens, [:user_id])
  end
end
