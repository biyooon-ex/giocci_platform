defmodule GiocciIntegrationTest.EngineRegistrarTest do
  use GiocciIntegrationTest.Case

  import ExUnit.CaptureLog

  defmodule SelectionPolicy do
    @behaviour GiocciRelay.EngineSelectionPolicy

    @impl true
    def init(opts), do: {:ok, Keyword.fetch!(opts, :test_pid)}

    @impl true
    def candidates_changed(_old, _new, test_pid), do: test_pid

    @impl true
    def select([engine | _], request, test_pid) do
      send(test_pid, {:engine_selected, request})
      {:ok, engine, test_pid}
    end
  end

  @relay_name default_relay_name()
  @engine_name default_engine_name()
  @client_name default_client_name()
  @async_message_timeout async_message_timeout()

  describe "unregistration and restart" do
    setup [:start_relay, :start_client, :start_engine]

    test "engine registered then stopped is removed from selection and registers again on restart" do
      assert :ok == Giocci.register_client(@relay_name)
      assert :ok == Giocci.save_module(@relay_name, GiocciIntegrationTest)

      assert 3 == Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})

      assert :ok == stop_engine()

      assert [] == GiocciRelay.EngineRegistrar.registered_engines()
      assert {:ok, []} == Giocci.Inspect.list_engines(@relay_name)

      assert {:ok, [GiocciIntegrationTest]} ==
               GiocciRelay.ModuleStore.list(@client_name)

      assert {:error, "engine_not_registered"} ==
               Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})

      assert :ok == start_engine()
      assert {:ok, [@engine_name]} == Giocci.Inspect.list_engines(@relay_name)
      assert 3 == Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})
    end

    test "unregistering an unknown or already removed engine succeeds without removing others" do
      assert :ok == Giocci.register_client(@relay_name)
      assert :ok == Giocci.save_module(@relay_name, GiocciIntegrationTest)

      assert {:ok, %{data: nil}} = unregister_engine("unknown_engine")
      assert {:ok, [@engine_name]} == Giocci.Inspect.list_engines(@relay_name)

      assert :ok == stop_engine()
      assert {:ok, %{data: nil}} = unregister_engine(@engine_name)
      assert {:ok, []} == Giocci.Inspect.list_engines(@relay_name)
      assert {:ok, [GiocciIntegrationTest]} == GiocciRelay.ModuleStore.list(@client_name)
    end

    test "malformed unregister requests do not reset engine registrations" do
      registrar = Process.whereis(GiocciRelay.EngineRegistrar)

      for term <- [
            %{data: %{engine_name: @engine_name}},
            %{measurements: %{}},
            %{data: %{engine_name: @engine_name}, measurements: []},
            %{data: %{engine_name: nil}, measurements: %{}}
          ] do
        assert {:error, "term_not_expected"} == unregister_engine_request(term)
        assert Process.whereis(GiocciRelay.EngineRegistrar) == registrar
        assert [@engine_name] == GiocciRelay.EngineRegistrar.registered_engines()
      end
    end

    test "engine stops within a bounded time when relay does not reply to unregistration" do
      :ok = :sys.suspend(GiocciRelay.EngineRegistrar)

      try do
        log =
          capture_log(fn ->
            {elapsed_us, :ok} = :timer.tc(fn -> stop_engine() end)
            assert elapsed_us >= 4_000_000
            assert elapsed_us < 8_000_000
          end)

        assert log =~ "Engine unregistration failed"
        assert log =~ "timeout:"
      after
        :ok = :sys.resume(GiocciRelay.EngineRegistrar)
      end
    end
  end

  describe "configured Engine selection policy" do
    setup do
      start_relay(
        engine_selection_policy: SelectionPolicy,
        engine_selection_policy_opts: [test_pid: self()]
      )

      start_client()
      start_engine()
      :ok
    end

    test "both synchronous and asynchronous execution use the configured policy" do
      mfargs = {GiocciIntegrationTest, :add, [1, 2]}
      assert :ok = Giocci.register_client(@relay_name)
      assert :ok = Giocci.save_module(@relay_name, GiocciIntegrationTest)

      assert 3 == Giocci.exec_func(@relay_name, mfargs)
      assert_receive {:engine_selected, %{mfargs: ^mfargs, client_name: @client_name}}

      assert :ok = Giocci.exec_func_async(@relay_name, mfargs, self())
      assert_receive {:engine_selected, %{mfargs: ^mfargs, client_name: @client_name}}
      assert_receive {:giocci, 3}, @async_message_timeout
    end
  end

  describe "default round-robin Engine selection" do
    setup [:start_relay, :start_client]

    test "concurrent Engine selections advance the rotation once per inquiry" do
      Enum.each(["A", "B", "C"], &register_fake_engine/1)

      assert ["A", "B", "C"] == GiocciRelay.EngineRegistrar.registered_engines()
      assert {:ok, "A"} = GiocciRelay.EngineRegistrar.select_engine(%{})
      assert {:ok, "B"} = GiocciRelay.EngineRegistrar.select_engine(%{})
      register_fake_engine("B")
      assert ["A", "B", "C"] == GiocciRelay.EngineRegistrar.registered_engines()
      assert {:ok, "C"} = GiocciRelay.EngineRegistrar.select_engine(%{})

      selections =
        1..60
        |> Task.async_stream(
          fn _ -> GiocciRelay.EngineRegistrar.select_engine(%{client_name: @client_name}) end,
          max_concurrency: 20
        )
        |> Enum.map(fn {:ok, {:ok, engine}} -> engine end)

      assert Enum.frequencies(selections) == %{"A" => 20, "B" => 20, "C" => 20}

      assert {:ok, %{data: nil}} = unregister_engine("B")
      assert ["A", "C"] == GiocciRelay.EngineRegistrar.registered_engines()
      assert {:ok, "A"} = GiocciRelay.EngineRegistrar.select_engine(%{})
      assert {:ok, "C"} = GiocciRelay.EngineRegistrar.select_engine(%{})
    end
  end

  defp unregister_engine(engine_name) do
    unregister_engine_request(%{data: %{engine_name: engine_name}, measurements: %{}})
  end

  defp unregister_engine_request(term) do
    zenoh_get_term("giocci/unregister/engine/#{@relay_name}", term)
  end

  defp register_fake_engine(engine_name) do
    session_id = Giocci.SessionManager.session_id()
    save_key = "giocci/save_module/relay/#{engine_name}"
    register_key = "giocci/register/engine/#{@relay_name}"
    payload = :erlang.term_to_binary(%{data: %{engine_name: engine_name}, measurements: %{}})
    {:ok, queryable_id} = Zenohex.Session.declare_queryable(session_id, save_key)

    try do
      task =
        Task.async(fn ->
          Zenohex.Session.get(session_id, register_key, 5_000, payload: payload)
        end)

      assert_receive %Zenohex.Query{key_expr: ^save_key, zenoh_query: query}, 5_000

      assert :ok =
               GiocciRelay.Utils.zenohex_reply(
                 query,
                 save_key,
                 {:ok, %{data: nil, measurements: %{}}}
               )

      assert {:ok, [%Zenohex.Sample{payload: reply}]} = Task.await(task, 6_000)
      assert {:ok, %{data: nil}} = :erlang.binary_to_term(reply)
    after
      :ok = Zenohex.Queryable.undeclare(queryable_id)
    end
  end
end
