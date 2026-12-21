defmodule GiocciIntegrationTest.Case do
  @moduledoc false

  use ExUnit.CaseTemplate

  import ExUnit.Assertions
  import ExUnit.Callbacks

  alias Zenohex.Matching.Status

  @relay_name "giocci_relay"
  @engine_name "giocci_engine"
  @client_name "giocci"
  @async_message_timeout 1000

  @relay_env_keys [
    :relay_name,
    :key_prefix,
    :zenoh_config_file_path,
    :engine_selection_policy,
    :engine_selection_policy_opts
  ]

  @client_env_keys [
    :client_name,
    :key_prefix,
    :zenoh_config_file_path
  ]

  @engine_env_keys [
    :engine_name,
    :relay_name,
    :key_prefix,
    :zenoh_config_file_path
  ]

  using opts do
    if Keyword.get(opts, :async, false) do
      raise ArgumentError, "GiocciIntegrationTest.Case does not support async: true"
    end

    quote do
      import GiocciIntegrationTest.Case

      @moduletag capture_log: true
    end
  end

  def default_relay_name, do: @relay_name
  def default_engine_name, do: @engine_name
  def default_client_name, do: @client_name
  def async_message_timeout, do: @async_message_timeout

  # Starts :giocci_relay with scoped Application env restoration.
  # Note: If a test restarts relay while :giocci_engine is running, LIFO on_exit
  # would stop relay before engine; stop engine first if both are restarted.
  def start_relay(opts_or_context \\ [])
  def start_relay(context) when is_map(context), do: start_relay([])

  def start_relay(opts) when is_list(opts) do
    start_app(:giocci_relay, [relay_name: @relay_name], @relay_env_keys, opts)
  end

  def stop_relay, do: stop_app(:giocci_relay)

  def start_client(opts_or_context \\ [])
  def start_client(context) when is_map(context), do: start_client([])

  def start_client(opts) when is_list(opts) do
    start_app(:giocci, [client_name: @client_name], @client_env_keys, opts)
  end

  def stop_client, do: stop_app(:giocci)

  def start_engine(opts_or_context \\ [])
  def start_engine(context) when is_map(context), do: start_engine([])

  def start_engine(opts) when is_list(opts) do
    start_app(
      :giocci_engine,
      [engine_name: @engine_name, relay_name: @relay_name],
      @engine_env_keys,
      opts
    )
  end

  def stop_engine, do: stop_app(:giocci_engine)

  def watch_relay_queryable(key) do
    {:ok, querier} = Zenohex.Session.declare_querier(Giocci.SessionManager.session_id(), key)
    on_exit(fn -> :ok = Zenohex.Querier.undeclare(querier) end)

    {:ok, listener} = Zenohex.Matching.declare_listener(querier)
    on_exit(fn -> :ok = Zenohex.Matching.undeclare_listener(listener) end)

    await_matching(true)
  end

  def await_matching(expected) do
    receive do
      %Status{matching: ^expected} -> :ok
      %Status{} -> await_matching(expected)
    after
      5_000 -> flunk("relay queryable matching did not become #{expected}")
    end
  end

  def zenoh_get_term(key, term, timeout \\ 5_000) do
    payload = :erlang.term_to_binary(term)

    assert {:ok, [%Zenohex.Sample{payload: reply}]} =
             Zenohex.Session.get(Giocci.SessionManager.session_id(), key, timeout,
               payload: payload
             )

    :erlang.binary_to_term(reply)
  end

  def compile_test_module(module, body) do
    on_exit({:cleanup_test_module, module}, fn ->
      :code.purge(module)
      :code.delete(module)
      :code.purge(module)
      :persistent_term.erase({Giocci.DynamicModule, module})
    end)

    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)

    try do
      [{^module, beam}] =
        Code.compile_string("""
        defmodule #{inspect(module)} do
        #{body}
        end
        """)

      beam
    after
      Code.put_compiler_option(:ignore_module_conflict, previous)
    end
  end

  def assert_connection_or_timeout_error(reason) do
    assert is_binary(reason), "Expected binary error reason, got: #{inspect(reason)}"

    assert String.starts_with?(reason, "connection_failed:") or
             String.starts_with?(reason, "timeout:"),
           "Expected connection_failed or timeout error, got: #{inspect(reason)}"
  end

  def assert_giocci_normal_scenario do
    assert :ok == Giocci.register_client(@relay_name)
    assert :ok == Giocci.save_module(@relay_name, GiocciIntegrationTest)
    assert 3 == Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})

    assert {:error, "function_not_defined: {GiocciIntegrationTest, :undefined_function, []}"} ==
             Giocci.exec_func(
               @relay_name,
               {GiocciIntegrationTest, :undefined_function, []}
             )

    :ok = Giocci.exec_func_async(@relay_name, {GiocciIntegrationTest, :add, [1, 2]}, self())

    assert_receive {:giocci, 3},
                   @async_message_timeout,
                   "Expected async response with result 3"

    assert :ok == Giocci.unregister_client(@relay_name)

    assert {:error, "relay_not_registered"} ==
             Giocci.save_module(@relay_name, GiocciIntegrationTest)

    assert {:error, "relay_not_registered"} ==
             Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})
  end

  defp start_app(app, defaults, allowed_keys, opts) do
    validated = Keyword.validate!(opts, allowed_keys)

    if app_started?(app) do
      raise ArgumentError, "#{inspect(app)} is already started; call stop_* before restarting"
    end

    target_env = Keyword.merge(defaults, validated)

    Enum.each(allowed_keys, fn key ->
      case Keyword.fetch(target_env, key) do
        {:ok, value} -> put_app_env(app, key, value)
        :error -> delete_app_env_if_set(app, key)
      end
    end)

    {:ok, _} = Application.ensure_all_started(app)
    on_exit(fn -> stop_app(app) end)
    :ok
  end

  defp app_started?(app) do
    Application.started_applications()
    |> List.keymember?(app, 0)
  end

  defp stop_app(app) do
    case Application.stop(app) do
      :ok -> :ok
      {:error, {:not_started, ^app}} -> :ok
    end
  end

  defp put_app_env(app, key, value) do
    previous = Application.fetch_env(app, key)
    :ok = Application.put_env(app, key, value)
    restore_app_env_on_exit(app, key, previous)
  end

  defp delete_app_env_if_set(app, key) do
    case Application.fetch_env(app, key) do
      {:ok, _} = previous ->
        :ok = Application.delete_env(app, key)
        restore_app_env_on_exit(app, key, previous)

      :error ->
        :ok
    end
  end

  defp restore_app_env_on_exit(app, key, previous) do
    on_exit(fn ->
      case previous do
        {:ok, previous_value} -> Application.put_env(app, key, previous_value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
