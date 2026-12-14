defmodule DeltaCrdt.DstMaxSyncSizeDataLossReproTest do
  use ExUnit.Case, async: true

  test "syncing more keys than max_sync_size preserves all keys without silent data loss" do
    {:ok, a} = DeltaCrdt.start_link(DeltaCrdt.AWLWWMap, sync_interval: 20, max_sync_size: 2)
    {:ok, b} = DeltaCrdt.start_link(DeltaCrdt.AWLWWMap, sync_interval: 20, max_sync_size: 2)

    for i <- 1..10 do
      DeltaCrdt.put(a, :"k#{i}", i)
    end

    DeltaCrdt.put(b, :b1, :vb1)
    DeltaCrdt.put(b, :b2, :vb2)
    DeltaCrdt.put(b, :b3, :vb3)

    DeltaCrdt.set_neighbours(a, [b])
    DeltaCrdt.set_neighbours(b, [a])

    expected =
      Map.new(1..10, fn i -> {:"k#{i}", i} end)
      |> Map.merge(%{b1: :vb1, b2: :vb2, b3: :vb3})

    assert eventually(fn ->
      DeltaCrdt.to_map(a) == expected and DeltaCrdt.to_map(b) == expected
    end),
           "expected both replicas to converge to all 13 keys, got A=#{inspect(DeltaCrdt.to_map(a))} B=#{inspect(DeltaCrdt.to_map(b))}"
  end

  test "default max_sync_size (200) does not destroy keys when syncing 250 keys" do
    {:ok, a} = DeltaCrdt.start_link(DeltaCrdt.AWLWWMap, sync_interval: 20)
    {:ok, b} = DeltaCrdt.start_link(DeltaCrdt.AWLWWMap, sync_interval: 20)

    for i <- 1..250, do: DeltaCrdt.put(a, i, i)

    DeltaCrdt.set_neighbours(a, [b])
    DeltaCrdt.set_neighbours(b, [a])

    assert eventually(fn ->
      map_size(DeltaCrdt.to_map(a)) == 250 and map_size(DeltaCrdt.to_map(b)) == 250
    end),
           "expected 250 keys on both replicas, got A=#{map_size(DeltaCrdt.to_map(a))} B=#{map_size(DeltaCrdt.to_map(b))}"
  end

  defp eventually(fun, attempts \\ 60) do
    if fun.() do
      true
    else
      if attempts > 0 do
        Process.sleep(25)
        eventually(fun, attempts - 1)
      else
        false
      end
    end
  end
end
