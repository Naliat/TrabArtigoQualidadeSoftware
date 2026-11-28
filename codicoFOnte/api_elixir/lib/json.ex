defmodule ApiElixir.Json do
  def encode(val) when is_map(val) do
    inner =
      val
      |> Enum.map(fn {k, v} -> ~s("#{k}":#{encode(v)}) end)
      |> Enum.join(",")

    "{#{inner}}"
  end

  def encode(val) when is_list(val) do
    inner = val |> Enum.map(&encode/1) |> Enum.join(",")
    "[#{inner}]"
  end

  def encode(val) when is_binary(val) do
    escaped =
      val
      |> String.replace("\\", "\\\\")
      |> String.replace("\"", "\\\"")

    ~s("#{escaped}")
  end

  def encode(val) when is_integer(val), do: Integer.to_string(val)
  def encode(val) when is_float(val), do: :erlang.float_to_binary(val, decimals: 2)
  def encode(true), do: "true"
  def encode(false), do: "false"
  def encode(nil), do: "null"
  def encode(val) when is_atom(val), do: encode(Atom.to_string(val))
end
