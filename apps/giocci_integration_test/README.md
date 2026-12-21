# GiocciIntegrationTest

Integration test suite for GiocciPlatform.

This application contains integration tests that verify the interaction between
GiocciPlatform components (client, relay, and engine). It includes a test module
(`GiocciIntegrationTest`) that is used to test module distribution and remote
execution across the system.

## Running Tests

From the project root:

```bash
mix test
```

This command automatically detects your environment and runs all integration tests appropriately.

## Test Coverage

- Client registration and unregistration with relay
- Module saving, distribution timing, and dynamically compiled modules
- Engine registration, unregistration, restart, and selection policies
- Synchronous and asynchronous function execution, including `measure_to`
- `GiocciPico` client integration
- Zenoh connection configuration (`ZENOHD_CONNECT_ENDPOINTS` and `zenoh_config_file_path`)
- Client, relay, and engine inspection (`mix test --only inspect`)
