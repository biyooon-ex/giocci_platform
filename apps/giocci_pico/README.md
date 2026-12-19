# GiocciPico

GiocciPico is an Elixir library for interacting with the GiocciPlatform. It allows you to save Elixir modules to remote engines and execute their functions across the network.

## Differences from Giocci

While [Giocci](https://github.com/biyooon-ex/giocci_platform/blob/main/apps/giocci/README.md)
uses [Zenohex](https://github.com/biyooon-ex/zenohex) and runs on UNIX,
GiocciPico uses [ZenohexPico](https://github.com/biyooon-ex/zenohex_pico)
and runs on AtomVM as a GiocciPlatform client.

GiocciPico supports client registration and unregistration, module saving, and synchronous function execution.
However, it does not support the following Giocci function:

- `exec_func_async/4` (asynchronous execution)

## Usage

Because GiocciPico uses ZenohexPico, it requires AtomVM with zenoh-pico built in.
Follow these steps to prepare the application and an AtomVM build for your target device:

1. Create an Elixir project for AtomVM and implement the application.
2. Flash AtomVM with zenoh-pico built in to the device.
3. Flash the application to the device.

### Create an Elixir project for AtomVM and implement the application

We provide the [GiocciPicoExample](https://github.com/biyooon-ex/giocci_pico_example)
repository as a concrete example of how to use GiocciPico.

GiocciPicoExample connects to Wi-Fi and zenohd, starts GiocciPico, registers a client,
saves a module, and executes functions. We hope it helps you implement your project.

> [!NOTE]
> The Elixir features available on AtomVM are limited because, unlike BEAM,
> AtomVM has a lightweight implementation designed to run on small devices.
> For example, the `String` module is not supported. Keep these limitations in mind
> when implementing your application. For details, see the
> [AtomVM repository](https://github.com/atomvm/AtomVM).

`apps/giocci_pico` itself sets `avm_esp32` as its default target, but this setting
is not inherited by a project that uses it as a dependency. If your project does
not set `avm_esp32` as the default target, run the following command before
fetching dependencies and use the same setting for subsequent Mix commands:

```sh
export MIX_TARGET=avm_esp32
```

### Flash AtomVM with zenoh-pico built in

After fetching the dependencies for your project, check the ZenohexPico version
used by GiocciPico in `mix.lock` and download the ZIP file for your target device
from the matching [ZenohexPico release](https://github.com/biyooon-ex/zenohex_pico/releases).

We currently provide a ZIP file for ESP32-S3 and have verified it works on M5Stack CoreS3.

Extract the ZIP file and follow the README in the extracted directory to flash
AtomVM to the device. You will also use the extracted directory in the following steps.

### Flash the application

Copy `avm_deps` from the extracted directory to the root directory of your Elixir
project for AtomVM. If an `avm_deps` directory already exists, back up any files
you need before replacing it with the `avm_deps` that corresponds to the extracted AtomVM.

Next, for ESP32, run the following commands in the project root directory to pack
the application and flash it to the device. Replace `/dev/your.usbserial` with
the serial port for your device.

```sh
mix atomvm.packbeam
mix atomvm.esp32.flash --port /dev/your.usbserial --baud 921600
```

For details on the Mix tasks, see [ExAtomVM](https://github.com/atomvm/exatomvm).

If you flash repeatedly, it may be convenient to add an alias like the following
to `project/0` in your project's `mix.exs`:

```elixir
def project do
  [
    # Other settings
    aliases: [
      flash: [
        "atomvm.packbeam",
        "atomvm.esp32.flash --port /dev/your.usbserial --baud 921600"
      ]
    ]
  ]
end
```

After setting the port, you can run `mix flash` to pack and flash the application.

You are now ready to use GiocciPico. Enjoy!
