defmodule NotesToSelf.Notes.Note do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  schema "notes" do
    belongs_to :user, NotesToSelf.Accounts.User
    field :ciphertext, :binary, redact: true
    field :nonce, :binary
    field :tag, :binary
    field :key_version, :integer
    field :check_back_date, :date
    field :read_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def create_changeset(note, attrs) do
    note
    |> change(attrs)
    |> validate_required([:user_id, :ciphertext, :nonce, :tag, :key_version, :check_back_date])
    |> foreign_key_constraint(:user_id)
  end
end
