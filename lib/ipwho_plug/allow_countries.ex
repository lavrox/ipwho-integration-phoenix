defmodule IPWhoPlug.AllowCountries do
  @moduledoc """
  Lets through only visitors from the listed countries. A visitor whose country
  is not known is let through unless `unknown: :block` is set.
  `plug IPWhoPlug` must run first.

      plug IPWhoPlug.AllowCountries, countries: ["AU", "NZ"]

  The options are those of `IPWhoPlug.BlockCountries`. An empty list is an error.
  """

  @behaviour Plug

  @impl true
  def init(options), do: IPWhoPlug.Rule.init(:allow, options)

  @impl true
  def call(conn, rule), do: IPWhoPlug.Rule.call(conn, rule)
end
