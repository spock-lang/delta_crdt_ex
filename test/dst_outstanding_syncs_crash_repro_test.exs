defmodule DeltaCrdt.DstOutstandingSyncsCrashReproTest do
  use ExUnit.Case, async: true

  test "set_neighbours after syncing a dead neighbour does not crash and live syncs are tracked" do
    {:ok, c} = DeltaCrdt.start_link(DeltaCrdt.AWLWWMap, sync_interval: 60_000)
    Process.flag(:trap_exit, true)

    # Sending two :set_neighbours back-to-back where the first references a dead registered name
    # stores {dead, 0} in outstanding_syncs due to inverted Enum.filter, crashing the second on fn {n, 1} ->.
    send(c, {:set_neighbours, [:nonexistent_dead_neighbour_repro]})
    send(c, {:set_neighbours, []})

    assert DeltaCrdt.to_map(c) == %{}
    assert Process.alive?(c)
    refute_receive {:EXIT, ^c, _}, 50

    # Live in-flight syncs must be tracked in outstanding_syncs until ack_diff arrives
    {:ok, n2} = DeltaCrdt.start_link(DeltaCrdt.AWLWWMap, sync_interval: 60_000)
    :sys.suspend(n2)
    DeltaCrdt.set_neighbours(c, [n2])
    _ = DeltaCrdt.to_map(c)
    assert :sys.get_state(c).outstanding_syncs == %{n2 => 1}
    :sys.resume(n2)
  end
end
