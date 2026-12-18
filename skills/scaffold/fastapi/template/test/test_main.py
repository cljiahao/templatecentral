from unittest.mock import Mock

import pytest

import main
from core.config import api_settings


def test_load_environment_reports_a_missing_env_file(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setattr(main, "find_dotenv", Mock(return_value=""))
    main.load_environment()
    assert "not found" in capsys.readouterr().out


def test_load_environment_loads_the_file_it_finds(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(main, "find_dotenv", Mock(return_value="/project/.env"))
    monkeypatch.setattr(main, "load_dotenv", load_dotenv := Mock())
    main.load_environment()
    load_dotenv.assert_called_once_with(dotenv_path="/project/.env")


def test_run_api_serves_the_app_on_the_configured_port(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(main.uvicorn, "run", run := Mock())
    main.run_api()
    (target,), options = run.call_args
    assert target == "app:app"
    assert (options["host"], options["port"]) == ("127.0.0.1", api_settings.API_PORT)
    assert options["log_config"] is None
