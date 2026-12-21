defmodule GiocciIntegrationTest.ModuleSavingTest do
  use GiocciIntegrationTest.Case

  @relay_name default_relay_name()
  @client_name default_client_name()

  describe "engine start timing" do
    setup [:start_relay, :start_client]

    test "engine starts before save_module - modules are distributed on registration" do
      assert :ok == Giocci.register_client(@relay_name)
      assert :ok == start_engine()
      assert :ok == Giocci.save_module(@relay_name, GiocciIntegrationTest)

      assert 3 == Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})
    end

    test "engine starts after save_module - modules are distributed on engine registration" do
      assert :ok == Giocci.register_client(@relay_name)
      assert :ok == Giocci.save_module(@relay_name, GiocciIntegrationTest)
      assert :ok == start_engine()

      assert 3 == Giocci.exec_func(@relay_name, {GiocciIntegrationTest, :add, [1, 2]})
    end
  end

  describe "dynamically compiled modules" do
    setup [:start_relay, :start_client, :start_engine]

    test "dynamically compiled module is saved and updated" do
      module = GiocciIntegrationTest.DynamicModule

      compile_test_module(module, """
        use Giocci.DynamicModule
        def add(a, b), do: a + b
      """)

      assert :ok == Giocci.register_client(@relay_name)
      assert :ok == Giocci.save_module(@relay_name, module)
      assert 3 == Giocci.exec_func(@relay_name, {module, :add, [1, 2]})

      compile_test_module(module, """
        use Giocci.DynamicModule
        def add(a, b), do: a + b + 1
      """)

      assert :ok == Giocci.save_module(@relay_name, module)
      assert 4 == Giocci.exec_func(@relay_name, {module, :add, [1, 2]})
    end

    test "redefining a dynamic module without use does not replace the saved BEAM" do
      module = GiocciIntegrationTest.StaleDynamicModule

      saved_beam =
        compile_test_module(module, """
          use Giocci.DynamicModule
          def add(a, b), do: a + b
        """)

      assert :ok == Giocci.register_client(@relay_name)
      assert :ok == Giocci.save_module(@relay_name, module)
      assert 3 == Giocci.exec_func(@relay_name, {module, :add, [1, 2]})

      compile_test_module(module, """
        def add(a, b), do: a + b + 1
      """)

      assert 4 == apply(module, :add, [1, 2])
      assert {:error, "dynamic_module_stale"} == Giocci.save_module(@relay_name, module)

      # Client and engine share this VM, so local redefinition also changes the engine's loaded code.
      assert {:ok, stored_modules} = GiocciRelay.ModuleStore.get()
      assert [{^module, ^saved_beam, _filename}] = stored_modules[@client_name]
    end
  end
end
