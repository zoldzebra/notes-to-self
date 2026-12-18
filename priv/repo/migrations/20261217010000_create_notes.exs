defmodule NotesToSelf.Repo.Migrations.CreateNotes do
  use Ecto.Migration

  def change do
    create table(:notes) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :ciphertext, :binary, null: false
      add :nonce, :binary, null: false
      add :tag, :binary, null: false
      add :key_version, :integer, null: false
      add :check_back_date, :date, null: false
      add :read_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:notes, [:user_id, :check_back_date], where: "read_at IS NULL")
    create constraint(:notes, :notes_nonce_length, check: "octet_length(nonce) = 12")
    create constraint(:notes, :notes_tag_length, check: "octet_length(tag) = 16")
    create constraint(:notes, :notes_key_version_positive, check: "key_version > 0")
  end
end
