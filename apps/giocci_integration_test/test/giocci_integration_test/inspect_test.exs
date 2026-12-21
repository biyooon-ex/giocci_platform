defmodule GiocciIntegrationTest.InspectTest do
  use GiocciIntegrationTest.Case

  import ExUnit.CaptureLog

  @moduletag :inspect

  @relay_name default_relay_name()
  @engine_name default_engine_name()
  @client_name default_client_name()

  describe "without engines" do
    setup [:start_relay, :start_client]

    test "local information and relay inspection work without registration or engines" do
      assert {:ok,
              %{
                client_name: @client_name,
                key_prefix: "",
                zenoh_id: zenoh_id,
                router_ids: router_ids,
                peer_ids: peer_ids
              }} = Giocci.Inspect.connection_info()

      assert is_binary(zenoh_id)
      assert is_list(router_ids)
      assert is_list(peer_ids)
      assert {:ok, []} = Giocci.Inspect.list_relays()
      assert {:ok, []} = Giocci.Inspect.list_engines(@relay_name)
      assert {:ok, []} = Giocci.Inspect.list_modules(@relay_name)

      assert {:error, "module_not_found"} =
               Giocci.Inspect.list_functions(@relay_name, GiocciIntegrationTest)

      assert {:error, "module_not_found"} =
               Giocci.Inspect.module_info(@relay_name, GiocciIntegrationTest)

      assert {:ok, relay_info} = Giocci.Inspect.relay_info(@relay_name)
      assert_runtime_info(relay_info, @relay_name, :giocci_relay)
      assert {:ok, %{rtt_ms: rtt}} = Giocci.Inspect.ping_relay(@relay_name)
      assert rtt >= 0
      assert {:ok, []} = Giocci.Inspect.list_relays()
    end

    test "multiple queryables on the same inspection key report an ambiguous reply" do
      key = "giocci/inspect/relay/#{@relay_name}"

      {:ok, queryable_id} =
        Zenohex.Session.declare_queryable(Giocci.SessionManager.session_id(), key)

      try do
        task = Task.async(fn -> Giocci.Inspect.list_engines(@relay_name, timeout: 1_000) end)
        assert_receive %Zenohex.Query{key_expr: ^key, zenoh_query: query}, 1_000

        {:ok, payload} = Giocci.Utils.encode({:ok, %{data: [], measurements: %{}}})
        assert :ok = Zenohex.Query.reply(query, key, payload)

        assert {:error, reason} = Task.await(task, 1_500)
        assert reason == "zenohex_error: expected one reply for '#{key}', got 2"
      after
        :ok = Zenohex.Queryable.undeclare(queryable_id)
      end
    end

    test "saved module information and functions reflect the relay's BEAM, not loaded code" do
      module = GiocciIntegrationTest.InspectedModule
      module_name = Atom.to_string(module)

      beam =
        compile_test_module(module, """
          use Giocci.DynamicModule
          defstruct [:value]
          defmacro sample(expr), do: expr
          def __custom__, do: :ok
          def add(a, b \\\\ 1), do: a + b
        """)

      assert :ok = Giocci.register_client(@relay_name)
      assert {:ok, [@relay_name]} = Giocci.Inspect.list_relays()
      assert :ok = Giocci.save_module(@relay_name, module)
      assert {:ok, [^module_name]} = Giocci.Inspect.list_modules(@relay_name)

      :code.purge(module)
      assert :code.delete(module)
      assert :code.is_loaded(module) == false

      assert {:ok, [{"__custom__", 0}, {"add", 1}, {"add", 2}]} =
               Giocci.Inspect.list_functions(@relay_name, module)

      assert :code.is_loaded(module) == false

      assert {:ok,
              %{
                module: ^module_name,
                beam_sha256: hash,
                beam_size_bytes: size,
                saved_at: %DateTime{time_zone: "Etc/UTC"} = saved_at
              }} = Giocci.Inspect.module_info(@relay_name, module)

      assert hash == Base.encode16(:crypto.hash(:sha256, beam), case: :lower)
      assert size == byte_size(beam)

      compile_test_module(module, """
        def add(a, b), do: a + b + 10
      """)

      assert {:ok, [{"__custom__", 0}, {"add", 1}, {"add", 2}]} =
               Giocci.Inspect.list_functions(@relay_name, module_name)

      assert {:ok, %{beam_sha256: ^hash, saved_at: ^saved_at}} =
               Giocci.Inspect.module_info(@relay_name, module_name)

      updated_beam =
        compile_test_module(module, """
          use Giocci.DynamicModule
          def add(a, b), do: a + b + 1
        """)

      assert :ok = Giocci.save_module(@relay_name, module)
      assert {:ok, [{"add", 2}]} = Giocci.Inspect.list_functions(@relay_name, module_name)

      assert {:ok, %{beam_sha256: updated_hash, saved_at: updated_at}} =
               Giocci.Inspect.module_info(@relay_name, module_name)

      assert updated_hash == Base.encode16(:crypto.hash(:sha256, updated_beam), case: :lower)
      assert updated_hash != hash
      assert DateTime.compare(updated_at, saved_at) == :gt
    end

    test "relay restart leaves client history but exposes missing registration" do
      assert :ok = Giocci.register_client(@relay_name)
      assert {:ok, [@relay_name]} = Giocci.Inspect.list_relays()

      watch_relay_queryable("giocci/inspect/relay/#{@relay_name}")
      assert :ok = stop_relay()
      await_matching(false)

      assert {:error, [%{relay: @relay_name, reason: reason}]} =
               Giocci.Inspect.list_relays(timeout: 250)

      assert_connection_or_timeout_error(reason)

      assert {:error, relay_error} = Giocci.Inspect.list_engines(@relay_name, timeout: 250)
      assert_connection_or_timeout_error(relay_error)

      assert :ok = start_relay()
      await_matching(true)

      assert {:error, [%{relay: @relay_name, reason: "client_not_registered"}]} =
               Giocci.Inspect.list_relays()

      log =
        capture_log(fn ->
          assert {:error, "client_not_registered"} =
                   Giocci.save_module(@relay_name, GiocciIntegrationTest)
        end)

      assert log =~ ~s|Giocci.register_client("#{@relay_name}")|

      assert :ok = Giocci.register_client(@relay_name)
      assert {:ok, [@relay_name]} = Giocci.Inspect.list_relays()
    end

    test "invalid stored BEAM is reported without changing stored state" do
      module_name = Atom.to_string(GiocciIntegrationTest)

      assert :ok =
               GiocciRelay.ModuleStore.put(
                 @client_name,
                 {GiocciIntegrationTest, <<1>>, ~c"invalid.beam"}
               )

      assert {:ok, [^module_name]} = Giocci.Inspect.list_modules(@relay_name)

      assert {:error, "invalid_beam"} =
               Giocci.Inspect.list_functions(@relay_name, module_name)

      assert {:error, "invalid_beam"} =
               Giocci.Inspect.module_info(@relay_name, module_name)

      assert {:ok, [^module_name]} = Giocci.Inspect.list_modules(@relay_name)
    end

    test "module queries use only this client's saved module namespace" do
      assert :ok =
               GiocciRelay.ModuleStore.put(
                 "another-client",
                 :code.get_object_code(GiocciIntegrationTest)
               )

      assert {:ok, []} = Giocci.Inspect.list_modules(@relay_name)

      assert {:error, "module_not_found"} =
               Giocci.Inspect.list_functions(@relay_name, GiocciIntegrationTest)

      assert :ok = Giocci.register_client(@relay_name)
      assert :ok = Giocci.save_module(@relay_name, GiocciIntegrationTest)

      assert {:ok, ["Elixir.GiocciIntegrationTest"]} =
               Giocci.Inspect.list_modules(@relay_name)

      assert {:ok, [{"add", 2}]} =
               Giocci.Inspect.list_functions(@relay_name, "Elixir.GiocciIntegrationTest")
    end
  end

  describe "with engine" do
    setup [:start_relay, :start_client, :start_engine]

    test "registered engines are listed and queried directly without client registration" do
      assert {:ok, [@engine_name]} = Giocci.Inspect.list_engines(@relay_name)
      assert {:ok, engine_info} = Giocci.Inspect.engine_info(@engine_name)
      assert_runtime_info(engine_info, @engine_name, :giocci_engine)
      assert {:ok, %{rtt_ms: rtt}} = Giocci.Inspect.ping_engine(@engine_name)
      assert rtt >= 0
      assert {:ok, []} = Giocci.Inspect.list_relays()

      assert :ok = stop_engine()
      assert {:ok, []} = Giocci.Inspect.list_engines(@relay_name)
      assert {:error, reason} = Giocci.Inspect.ping_engine(@engine_name, timeout: 250)
      assert_connection_or_timeout_error(reason)
    end
  end

  describe "with key_prefix" do
    test "a key prefix containing inspect preserves ordinary registration and save results" do
      prefix = "tenant/inspect/demo"
      start_relay(key_prefix: prefix)
      start_client(key_prefix: prefix)

      assert :ok = Giocci.register_client(@relay_name, measure_to: self())

      assert_receive {:giocci_measurements,
                      %{
                        client_send_timestamp_to_relay: _,
                        client_recv_timestamp_from_relay: _,
                        client_to_relay: _
                      }}

      assert :ok = Giocci.save_module(@relay_name, GiocciIntegrationTest)
      assert {:ok, [@relay_name]} = Giocci.Inspect.list_relays()

      assert {:ok, ["Elixir.GiocciIntegrationTest"]} =
               Giocci.Inspect.list_modules(@relay_name)
    end
  end

  defp assert_runtime_info(info, expected_name, app) do
    assert info.name == expected_name
    assert info.giocci_version == to_string(Application.spec(app, :vsn))
    assert info.elixir_version == System.version()
    assert info.otp_release == System.otp_release()
    assert is_binary(info.system_architecture)
    assert is_integer(info.uptime_ms) and info.uptime_ms >= 0
    assert is_integer(info.schedulers_online) and info.schedulers_online > 0
  end
end
