Application.put_env(:phoenix, :json_library, Jason)
{:ok, _} = Application.ensure_all_started(:phoenix)
ExUnit.start(capture_log: true)
