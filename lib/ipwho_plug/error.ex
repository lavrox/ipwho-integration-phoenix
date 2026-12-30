defmodule IPWhoPlug.Error do
  @moduledoc """
  A failed lookup, as given to `:on_error`. It never holds the API key or the
  HTTP client's own error.
  """

  defexception [:code, :status, :message]

  @type t :: %__MODULE__{code: String.t(), status: pos_integer() | nil, message: String.t()}
end
