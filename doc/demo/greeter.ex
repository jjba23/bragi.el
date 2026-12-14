defmodule Greeter do
  @moduledoc """
  The skald at the door.

  One name is answered with one verse, and a hall of names with a
  verse each.
  """

  @doc """
  Say one verse to `name`.

  ## Parameters

    * `name` - who the verse is for
    * `hall` - where the verse is said

  ## Examples

      iex> Greeter.greet("Bragi")
      "Hail, Bragi! Welcome to Valhöll."
  """
  def greet(name, hall \\ "Valhöll") do
    "Hail, #{name}! Welcome to #{hall}."
  end
end
