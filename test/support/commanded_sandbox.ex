defmodule SandboxDemo.CommandedSandbox do
  @moduledoc """
  Starts a fresh Commanded tree per test, within the main OTP application.
  ExUnit stops this tree before on_exit callbacks release the SQL transaction.
  Names are bounded by test modules and declared ExUnit parameter sets.
  """
  use Supervisor

  alias SandboxDemo.Articles.Projector

  defstruct [:application_name, :test_pid]

  @doc """
  Application name for a test module and parameter set, called from `setup_all`.

  The `setup_all` context holds the module, its tags and its parameters, so
  concurrent parameter sets get different names that are reused across runs.
  """
  def application_name(%{module: module} = setup_all_context) do
    Module.concat(module, "App#{:erlang.phash2(setup_all_context)}")
  end

  # No readiness handshake: Commanded registers the projector for strong
  # consistency when it starts, and after_start/1 runs before any event.
  def start!(application_name) do
    sandbox = %__MODULE__{application_name: application_name, test_pid: self()}
    Mimic.stub(SandboxDemo, :application, fn -> application_name end)
    ExUnit.Callbacks.start_supervised!({__MODULE__, sandbox})
  end

  def start_link(sandbox), do: Supervisor.start_link(__MODULE__, sandbox)

  @impl Supervisor
  def init(%__MODULE__{} = sandbox) do
    # The projector also calls SandboxDemo.application(), so it needs the
    # test's Mimic allowance as well as SQL access.
    on_start = fn ->
      SandboxDemoWeb.Sandbox.allow(SandboxDemo.Repo, sandbox.test_pid, self())
      :ok
    end

    # Checkpoints live in SQL. Distinct names prevent concurrent transactions
    # from contending for the same projection_versions row.
    children = [
      {SandboxDemo, name: sandbox.application_name},
      {Projector,
       application: sandbox.application_name,
       name: "#{sandbox.application_name}:articles",
       state: %{on_start: on_start}}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
