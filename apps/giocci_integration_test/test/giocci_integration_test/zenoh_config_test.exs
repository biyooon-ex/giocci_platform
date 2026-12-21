defmodule GiocciIntegrationTest.ZenohConfigTest do
  use GiocciIntegrationTest.Case

  @giocci_zenoh_config_path Path.expand("../../../giocci/config/zenoh.json5", __DIR__)
  @giocci_relay_zenoh_config_path Path.expand("../../../giocci_relay/config/zenoh.json5", __DIR__)
  @giocci_engine_zenoh_config_path Path.expand(
                                     "../../../giocci_engine/config/zenoh.json5",
                                     __DIR__
                                   )

  describe "operation when ZENOHD_CONNECT_ENDPOINTS is set" do
    test "single endpoint: connects all components and normal scenario works" do
      start_all_with_endpoints("tcp/localhost:7447")
      assert_giocci_normal_scenario()
    end

    test "multiple comma-separated endpoints with spaces: connects and works" do
      # Using the multiple endpoints to test the comma-separated parsing while keeping
      # the test self-contained on a local machine
      start_all_with_endpoints("tcp/localhost:7447, tcp/192.168.0.95:7447")
      assert_giocci_normal_scenario()
    end

    test "trailing comma with whitespace: whitespace-only segments are ignored" do
      start_all_with_endpoints("tcp/localhost:7447, ")
      assert_giocci_normal_scenario()
    end

    test "empty string: does not override connect.endpoints and normal scenario works" do
      start_all_with_endpoints("")
      assert_giocci_normal_scenario()
    end

    test "commas-only: does not override connect.endpoints and normal scenario works" do
      start_all_with_endpoints(",,")
      assert_giocci_normal_scenario()
    end
  end

  describe "operation with zenoh_config_file_path" do
    test "all components start and normal scenario works with zenoh_config_file_path" do
      with_system_env("ZENOHD_CONNECT_ENDPOINTS", "tcp/localhost:7447", fn ->
        start_relay(zenoh_config_file_path: @giocci_relay_zenoh_config_path)
        start_client(zenoh_config_file_path: @giocci_zenoh_config_path)
        start_engine(zenoh_config_file_path: @giocci_engine_zenoh_config_path)
      end)

      assert_giocci_normal_scenario()
    end
  end

  defp start_all_with_endpoints(endpoints) do
    with_system_env("ZENOHD_CONNECT_ENDPOINTS", endpoints, fn ->
      start_relay()
      start_client()
      start_engine()
    end)
  end

  defp with_system_env(var, value, fun) do
    previous = System.fetch_env(var)
    :ok = System.put_env(var, value)

    try do
      fun.()
    after
      case previous do
        {:ok, previous_value} -> System.put_env(var, previous_value)
        :error -> System.delete_env(var)
      end
    end
  end
end
