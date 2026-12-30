defmodule IPWhoPlug.BlockCountries do
  @moduledoc """
  Refuses visitors from the listed countries. `plug IPWhoPlug` must run first.

      plug IPWhoPlug.BlockCountries, countries: ["AQ"]

  Options:

    * `:countries` - two-letter country codes.
    * `:unknown` - `:allow` (default) or `:block`, for visitors whose country is
      not known.
    * `:status` - the refusal's status. Default 403.
    * `:on_block` - your own response, as `&Module.function/1`, which takes and
      returns the conn.
  """

  @behaviour Plug

  @impl true
  def init(options), do: IPWhoPlug.Rule.init(:block, options)

  @impl true
  def call(conn, rule), do: IPWhoPlug.Rule.call(conn, rule)
end
