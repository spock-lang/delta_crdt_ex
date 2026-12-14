defmodule DeltaCrdt.AWLWWMap do
  defstruct dots: MapSet.new(),
            dot_cloud: MapSet.new(),
            value: %{}

  require Logger

  @doc false
  def new(), do: %__MODULE__{}

  defmodule Dots do
    @moduledoc false

    def compress(dots = %MapSet{}) do
      {dots_map, _cloud} = compact(%{}, dots)
      dots_map
    end

    def compact(dots_map, cloud) when is_map(dots_map) do
      grouped =
        Enum.reduce(cloud, %{}, fn {node_id, counter}, acc ->
          Map.update(acc, node_id, [counter], &[counter | &1])
        end)

      Enum.reduce(grouped, {dots_map, MapSet.new()}, fn {node_id, counters}, {dmap, rem_cloud} ->
        cur = Map.get(dmap, node_id, 0)

        {new_cur, leftover} =
          counters
          |> Enum.sort()
          |> Enum.reduce({cur, []}, fn c, {acc_cur, left} ->
            cond do
              c <= acc_cur -> {acc_cur, left}
              c == acc_cur + 1 -> {c, left}
              true -> {acc_cur, [{node_id, c} | left]}
            end
          end)

        dmap = if new_cur > cur, do: Map.put(dmap, node_id, new_cur), else: dmap
        rem_cloud = Enum.reduce(leftover, rem_cloud, &MapSet.put(&2, &1))
        {dmap, rem_cloud}
      end)
    end

    def decompress(dots = %MapSet{}), do: dots

    def decompress(dots) do
      Enum.flat_map(dots, fn {i, x} ->
        Enum.map(1..x, fn y -> {i, y} end)
      end)
    end

    def next_dot(i, c = %MapSet{}) do
      Logger.warning("inefficient next_dot computation")
      next_dot(i, compress(c))
    end

    def next_dot(i, c) do
      {i, Map.get(c, i, 0) + 1}
    end

    def union(dots1 = %MapSet{}, dots2 = %MapSet{}) do
      MapSet.union(dots1, dots2)
    end

    def union(dots1 = %MapSet{}, dots2), do: union(dots2, dots1)

    def union(dots1, dots2) do
      Enum.reduce(dots2, dots1, fn {c, i}, dots_map ->
        Map.update(dots_map, c, i, fn
          x when x > i -> x
          _x -> i
        end)
      end)
    end

    def union_context(dots1 = %MapSet{}, cloud1, dots2 = %MapSet{}, cloud2) do
      {MapSet.union(dots1, dots2), MapSet.union(cloud1, cloud2)}
    end

    def union_context(dots1 = %MapSet{}, cloud1, dots2, cloud2) when is_map(dots2) do
      union_context(dots2, cloud2, dots1, cloud1)
    end

    def union_context(dots1, cloud1, dots2 = %MapSet{}, cloud2) when is_map(dots1) do
      compact(dots1, MapSet.union(cloud1, MapSet.union(dots2, cloud2)))
    end

    def union_context(dots1, cloud1, dots2, cloud2) when is_map(dots1) and is_map(dots2) do
      merged = union(dots1, dots2)
      compact(merged, MapSet.union(cloud1, cloud2))
    end

    def difference_context(dots1, dots2 = %MapSet{}, cloud2) do
      Enum.reject(dots1, fn dot ->
        MapSet.member?(dots2, dot) or MapSet.member?(cloud2, dot)
      end)
      |> MapSet.new()
    end

    def difference_context(dots1, dots2, cloud2) when is_map(dots2) do
      Enum.reject(dots1, fn dot ->
        member?(dots2, dot) or MapSet.member?(cloud2, dot)
      end)
      |> MapSet.new()
    end

    def difference(dots1 = %MapSet{}, dots2 = %MapSet{}) do
      MapSet.difference(dots1, dots2)
    end

    def difference(_dots1, _dots2 = %MapSet{}), do: raise("this should not happen")

    def difference(dots1, dots2) do
      Enum.reject(dots1, fn dot ->
        member?(dots2, dot)
      end)
      |> MapSet.new()
    end

    def member?(dots = %MapSet{}, dot = {_, _}) do
      MapSet.member?(dots, dot)
    end

    def member?(dots, {i, x}) do
      Map.get(dots, i, 0) >= x
    end

    def strict_expansion?(_dots = %MapSet{}, _delta_dots) do
      raise "we should not get here"
    end

    def strict_expansion?(dots, delta_dots) do
      Enum.all?(min_dots(delta_dots), fn {i, x} ->
        Map.get(dots, i, 0) + 1 >= x
      end)
    end

    def min_dots(dots = %MapSet{}) do
      Enum.reduce(dots, %{}, fn {i, x}, min ->
        Map.update(min, i, x, fn
          min when min < x -> min
          _min -> x
        end)
      end)
    end

    def min_dots(_dots) do
      %{}
    end
  end

  def add(key, value, i, state) do
    rem = remove(key, i, state)

    add =
      fn aw_set, context ->
        aw_set_add(i, {value, System.monotonic_time(:nanosecond)}, {aw_set, context})
      end
      |> apply_op(key, state)

    case MapSet.size(rem.dots) do
      0 -> add
      _ -> join(rem, add, [key])
    end
  end

  @doc false
  def compress_dots(state) do
    {dots_map, cloud} = Dots.compact(%{}, MapSet.union(state.dots, Map.get(state, :dot_cloud, MapSet.new())))
    %{state | dots: dots_map, dot_cloud: cloud}
  end

  defp aw_set_add(i, el, {aw_set, c}) do
    d = Dots.next_dot(i, c)
    {%{el => MapSet.new([d])}, MapSet.put(Map.get(aw_set, el, MapSet.new()), d)}
  end

  defp apply_op(op, key, %{value: m, dots: c}) do
    {val, c_p} = op.(Map.get(m, key, %{}), c)

    %__MODULE__{
      dots: MapSet.new(c_p),
      value: %{key => val}
    }
  end

  def remove(key, _i, state) do
    %{value: val} = state

    to_remove_dots =
      case Map.fetch(val, key) do
        {:ok, value} -> Enum.flat_map(value, fn {_val, to_remove_dots} -> to_remove_dots end)
        :error -> []
      end

    %__MODULE__{
      dots: MapSet.new(to_remove_dots),
      value: %{}
    }
  end

  @doc false
  def node_ids_in_use(%{value: values}) do
    for {_key, elements} <- values,
        {_element, dots} <- elements,
        {node_id, _counter} <- dots,
        into: MapSet.new(),
        do: node_id
  end

  def clear(_i, state) do
    Map.put(state, :value, %{})
  end

  @doc false
  def join(delta1, delta2, keys) do
    c1 = Map.get(delta1, :dot_cloud, MapSet.new())
    c2 = Map.get(delta2, :dot_cloud, MapSet.new())
    {new_dots, new_cloud} = Dots.union_context(delta1.dots, c1, delta2.dots, c2)

    join_or_maps(delta1, delta2, [:join_or_maps, :join_dot_sets], keys)
    |> Map.put(:dots, new_dots)
    |> Map.put(:dot_cloud, new_cloud)
  end

  @doc false
  def join_or_maps(delta1, delta2, nested_joins, keys) do
    resolved_conflicts =
      Enum.flat_map(keys, fn key ->
        sub_delta1 = Map.put(delta1, :value, Map.get(delta1.value, key, %{}))

        sub_delta2 = Map.put(delta2, :value, Map.get(delta2.value, key, %{}))

        keys =
          (Map.keys(sub_delta1.value) ++ Map.keys(sub_delta2.value))
          |> Enum.uniq()

        [next_join | other_joins] = nested_joins

        %{value: new_sub} =
          apply(__MODULE__, next_join, [sub_delta1, sub_delta2, other_joins, keys])

        if Enum.empty?(new_sub) do
          []
        else
          [{key, new_sub}]
        end
      end)
      |> Map.new()

    new_val =
      Map.drop(delta1.value, keys)
      |> Map.merge(Map.drop(delta2.value, keys))
      |> Map.merge(resolved_conflicts)

    %__MODULE__{
      value: new_val
    }
  end

  @doc false
  def join_dot_sets(%{value: s1, dots: c1} = d1, %{value: s2, dots: c2} = d2, [], _keys) do
    s1 = MapSet.new(s1)
    s2 = MapSet.new(s2)
    cloud1 = Map.get(d1, :dot_cloud, MapSet.new())
    cloud2 = Map.get(d2, :dot_cloud, MapSet.new())

    new_s =
      [
        MapSet.intersection(s1, s2),
        Dots.difference_context(s1, c2, cloud2),
        Dots.difference_context(s2, c1, cloud1)
      ]
      |> Enum.reduce(&MapSet.union/2)

    %__MODULE__{value: new_s}
  end

  def read(%{value: values}) do
    Map.new(values, fn {key, values} ->
      {{val, _ts}, _c} = Enum.max_by(values, fn {{_val, ts}, _c} -> ts end)
      {key, val}
    end)
  end

  def read(_crdt, []), do: %{}

  def read(%{value: values}, keys) when is_list(keys) do
    read(%{value: Map.take(values, keys)})
  end

  def read(crdt, key) do
    read(crdt, [key])
  end
end
