defmodule GiocciIntegrationTest.GiocciPicoTest do
  use GiocciIntegrationTest.Case

  @relay_name default_relay_name()
  @pico_client_name "giocci_pico"

  setup [:start_relay, :start_engine, :start_pico_client]

  test "giocci pico normal scenario" do
    assert :ok == GiocciPico.register_client(@relay_name)
    assert :ok == GiocciPico.save_module(@relay_name, GiocciIntegrationTest)

    assert 3 == GiocciPico.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})

    assert {:error, "function_not_defined: {GiocciIntegrationTest, :undefined_function, []}"} ==
             GiocciPico.exec_func(
               @relay_name,
               {GiocciIntegrationTest, :undefined_function, []}
             )

    assert :ok == GiocciPico.unregister_client(@relay_name)

    assert {:error, "relay_not_registered"} ==
             GiocciPico.save_module(@relay_name, GiocciIntegrationTest)

    assert {:error, "relay_not_registered"} ==
             GiocciPico.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})
  end

  defp start_pico_client(_context) do
    {:ok, config} = ZenohexPico.Config.default()
    {:ok, config} = ZenohexPico.Config.insert(config, :mode, "client")
    {:ok, config} = ZenohexPico.Config.insert(config, :connect, "tcp/localhost:7447")

    {:ok, _} =
      start_supervised(
        {GiocciPico, zenohex_pico_config: config, client_name: @pico_client_name, key_prefix: ""}
      )

    :ok
  end
end
