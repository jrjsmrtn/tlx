# Example: StateMachine pattern — connection lifecycle
#
# Demonstrates TLX.Patterns.OTP.StateMachine.
# Equivalent to a gen_statem with 4 states and 6 events.

defmodule Examples.ConnectionSpec do
  use TLX.Patterns.OTP.StateMachine,
    states: [:disconnected, :connecting, :connected, :error],
    initial: :disconnected,
    events: [
      # Fairness is what makes `eventually_connected` true. `establish` needs the
      # strong form, because `timeout` can disable it again and again.
      connect: [from: :disconnected, to: :connecting, fairness: :weak],
      establish: [from: :connecting, to: :connected, fairness: :strong],
      timeout: [from: :connecting, to: :error],
      disconnect: [from: :connected, to: :disconnected],
      recover: [from: :error, to: :disconnected, fairness: :weak],
      retry: [from: :error, to: :connecting]
    ]

  # Pattern auto-generates: variable :state, :disconnected
  #                          valid_state invariant
  #                          one action per event with guards

  # Extend with custom properties:
  property :eventually_connected, always(eventually(e(state == :connected)))
end
