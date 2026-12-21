defmodule GiocciIntegrationTest.ClientRegistrationTest do
  use GiocciIntegrationTest.Case

  @relay_name default_relay_name()
  @client_name default_client_name()

  describe "when relay is not started" do
    setup [:start_client]

    test "relay not started - register_client fails" do
      result = Giocci.register_client(@relay_name)
      assert {:error, error_msg} = result

      assert String.starts_with?(error_msg, "connection_failed: "),
             "Expected connection_failed but got: #{inspect(result)}"

      assert String.contains?(error_msg, "may not be running"),
             "Expected 'may not be running' message but got: #{inspect(result)}"
    end
  end

  describe "registration and unregistration" do
    setup [:start_relay, :start_client]

    test "unregistration is idempotent without local history and leaves other clients intact" do
      assert :ok = Giocci.unregister_client(@relay_name)
      assert :ok = Giocci.unregister_client(@relay_name)

      assert {:ok, %{data: nil}} = client_registration_request("register", "another-client")

      assert :ok =
               GiocciRelay.ModuleStore.put(
                 "another-client",
                 :code.get_object_code(GiocciIntegrationTest)
               )

      assert :ok = Giocci.register_client(@relay_name)
      assert :ok = Giocci.save_module(@relay_name, GiocciIntegrationTest)
      assert :ok = Giocci.unregister_client(@relay_name)
      assert :ok = Giocci.unregister_client(@relay_name)

      assert GiocciRelay.ClientRegistrar.registered?("another-client")
      assert {:ok, [GiocciIntegrationTest]} = GiocciRelay.ModuleStore.list("another-client")
      assert {:ok, [GiocciIntegrationTest]} = GiocciRelay.ModuleStore.list(@client_name)
    end

    test "malformed client registration requests preserve existing registrations" do
      assert :ok = Giocci.register_client(@relay_name)
      assert {:ok, %{data: nil}} = client_registration_request("register", "another-client")

      registrar = Process.whereis(GiocciRelay.ClientRegistrar)

      for operation <- ["register", "unregister"],
          term <- [
            %{},
            %{measurements: %{}},
            %{data: %{client_name: @client_name}},
            %{data: %{client_name: @client_name}, measurements: []},
            %{data: %{client_name: nil}, measurements: %{}},
            %{data: [], measurements: %{}}
          ] do
        assert {:error, "term_not_expected"} ==
                 client_registration_request_term(operation, term)

        assert Process.whereis(GiocciRelay.ClientRegistrar) == registrar
        assert GiocciRelay.ClientRegistrar.registered?(@client_name)
        assert GiocciRelay.ClientRegistrar.registered?("another-client")
      end

      assert :ok = Giocci.unregister_client(@relay_name)
      refute GiocciRelay.ClientRegistrar.registered?(@client_name)
      assert GiocciRelay.ClientRegistrar.registered?("another-client")
    end

    test "unregistration failure keeps local registration and can be retried" do
      assert :ok = Giocci.register_client(@relay_name)
      watch_relay_queryable("giocci/unregister/client/#{@relay_name}")
      assert :ok = stop_relay()
      await_matching(false)

      assert {:error, reason} = Giocci.unregister_client(@relay_name, timeout: 250)
      assert_connection_or_timeout_error(reason)

      assert %{registered_relays: [@relay_name]} = Giocci.Worker.inspection_info()

      assert :ok = start_relay()
      await_matching(true)
      assert :ok = Giocci.unregister_client(@relay_name)
      assert {:ok, []} = Giocci.Inspect.list_relays()
    end
  end

  describe "unregistration impact on saved modules and execution" do
    setup [:start_relay, :start_client, :start_engine]

    test "unregistration preserves modules and requires re-registration for save and execution" do
      assert :ok = Giocci.register_client(@relay_name)
      assert :ok = Giocci.save_module(@relay_name, GiocciIntegrationTest)
      assert 3 == Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})

      assert :ok = Giocci.unregister_client(@relay_name, measure_to: self())

      assert_receive {:giocci_measurements,
                      %{
                        client_send_timestamp_to_relay: _,
                        relay_recv_timestamp_from_client: _,
                        relay_send_timestamp_to_client: _,
                        client_recv_timestamp_from_relay: _,
                        client_to_relay: _,
                        relay_to_client: _
                      }}

      refute GiocciRelay.ClientRegistrar.registered?(@client_name)
      assert {:ok, []} = Giocci.Inspect.list_relays()
      assert {:ok, [GiocciIntegrationTest]} = GiocciRelay.ModuleStore.list(@client_name)
      assert {:ok, ["Elixir.GiocciIntegrationTest"]} = Giocci.Inspect.list_modules(@relay_name)

      assert {:error, "relay_not_registered"} =
               Giocci.save_module(@relay_name, GiocciIntegrationTest)

      assert {:error, "relay_not_registered"} =
               Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})

      assert {:error, "relay_not_registered"} =
               Giocci.exec_func_async(
                 @relay_name,
                 {GiocciIntegrationTest, :add, [1, 2]},
                 self()
               )

      assert :ok = Giocci.register_client(@relay_name)
      assert 3 == Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})
      assert {:ok, [GiocciIntegrationTest]} = GiocciRelay.ModuleStore.list(@client_name)
    end

    test "unregistration for a shared name leaves another local registration stale" do
      assert :ok = Giocci.register_client(@relay_name)
      assert :ok = Giocci.save_module(@relay_name, GiocciIntegrationTest)

      assert {:ok, %{data: nil}} =
               client_registration_request("unregister", @client_name)

      assert {:error, [%{relay: @relay_name, reason: "client_not_registered"}]} =
               Giocci.Inspect.list_relays()

      assert {:error, "client_not_registered"} =
               Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})

      assert {:ok, %{data: nil}} = client_registration_request("register", @client_name)
      assert 3 == Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})

      assert :ok = Giocci.unregister_client(@relay_name)
      assert {:ok, []} = Giocci.Inspect.list_relays()
    end
  end

  defp client_registration_request(operation, client_name) do
    client_registration_request_term(
      operation,
      %{data: %{client_name: client_name}, measurements: %{}}
    )
  end

  defp client_registration_request_term(operation, term) do
    zenoh_get_term("giocci/#{operation}/client/#{@relay_name}", term)
  end
end
