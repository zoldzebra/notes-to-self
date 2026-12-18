defmodule NotesToSelf.Repo.Migrations.AddReadNoteIndex do
  use Ecto.Migration

  def change do
    create index(:notes, [:user_id, :read_at], where: "read_at IS NOT NULL")
  end
end
