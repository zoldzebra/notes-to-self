defmodule NotesToSelfWeb.CoreComponents do
  @moduledoc false

  def translate_error({message, opts}) do
    Enum.reduce(opts, message, fn {key, value}, result ->
      String.replace(result, "%{#{key}}", fn _ -> to_string(value) end)
    end)
  end
end
