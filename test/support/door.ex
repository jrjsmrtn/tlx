# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.DoorSpec do
  @moduledoc "A door that locks. Three wrong codes block it."
  use TLX.Spec

  variable :state, :closed
  variable :tries, 0

  action :open_door do
    guard e(state == :closed)
    next :state, :open
  end

  action :close_door do
    guard e(state == :open)
    next :state, :closed
  end

  action :lock_door do
    guard e(state == :closed)
    next :state, :locked
  end

  action :wrong_code do
    guard e(state == :locked and tries < 3)
    next :tries, e(tries + 1)
  end

  action :right_code do
    guard e(state == :locked and tries < 3)
    next :state, :closed
    next :tries, 0
  end
end

defmodule TLX.Door do
  @moduledoc "The door. Its bugs: `:opens_locked` and `:counts_on`."
  use GenServer

  def start_link(bug), do: GenServer.start_link(__MODULE__, bug)

  @impl true
  def init(bug), do: {:ok, %{status: :closed, wrong: 0, bug: bug}}

  @impl true
  def handle_call(:open, _, %{status: :closed} = s), do: {:reply, :ok, %{s | status: :open}}

  def handle_call(:open, _, %{status: :locked, bug: :opens_locked} = s),
    do: {:reply, :ok, %{s | status: :open}}

  def handle_call(:close, _, %{status: :open} = s), do: {:reply, :ok, %{s | status: :closed}}
  def handle_call(:lock, _, %{status: :closed} = s), do: {:reply, :ok, %{s | status: :locked}}

  def handle_call({:unlock, 42}, _, %{status: :locked, wrong: w} = s) when w < 3,
    do: {:reply, :ok, %{s | status: :closed, wrong: 0}}

  def handle_call({:unlock, _}, _, %{status: :locked, wrong: w, bug: bug} = s)
      when w < 3 or bug == :counts_on,
      do: {:reply, :error, %{s | wrong: w + 1}}

  # Locks, then opens, in two callbacks.
  def handle_call(:lock_and_open, _, s),
    do: {:reply, :ok, %{s | status: :locked}, {:continue, :open}}

  def handle_call(:stop, _, s), do: {:stop, :normal, :ok, %{s | status: :open}}
  def handle_call(_, _, s), do: {:reply, :error, s}

  @impl true
  def handle_continue(:open, s), do: {:noreply, %{s | status: :open}}

  @impl true
  def handle_cast(:stop, s), do: {:stop, :normal, %{s | status: :open}}

  def handle_cast(request, s) do
    {:reply, _, s} = handle_call(request, nil, s)
    {:noreply, s}
  end
end

defmodule TLX.DoorStatem do
  @moduledoc "The same door as a `gen_statem`, in the callback mode given to `start_link/2`."
  @behaviour :gen_statem

  def start_link(mode, bug \\ nil), do: :gen_statem.start_link(__MODULE__, {mode, bug}, [])

  @impl true
  def callback_mode, do: Process.get(:mode, :handle_event_function)

  @impl true
  def init({mode, bug}) do
    Process.put(:mode, mode)
    {:ok, :closed, bug}
  end

  def closed(type, event, bug), do: handle_event(type, event, :closed, bug)
  def open(type, event, bug), do: handle_event(type, event, :open, bug)
  def locked(type, event, bug), do: handle_event(type, event, :locked, bug)

  @impl true
  def handle_event({:call, from}, event, state, bug) do
    case {event, state} do
      {:open, :closed} -> {:next_state, :open, bug, {:reply, from, :ok}}
      {:open, :locked} when bug == :opens_locked -> {:next_state, :open, bug, {:reply, from, :ok}}
      {:close, :open} -> {:next_state, :closed, bug, {:reply, from, :ok}}
      {:lock, :closed} -> {:next_state, :locked, bug, {:reply, from, :ok}}
      # Waits until the door is closed.
      {:lock, :open} -> {:keep_state_and_data, :postpone}
      _ -> {:keep_state_and_data, {:reply, from, :error}}
    end
  end
end
