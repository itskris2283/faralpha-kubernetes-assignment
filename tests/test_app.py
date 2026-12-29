from pathlib import Path
import sys
from unittest.mock import MagicMock
import pytest
from pymongo.errors import PyMongoError

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import app as flask_module


@pytest.fixture
def client():
    flask_module.app.config["TESTING"] = True
    with flask_module.app.test_client() as test_client:
        yield test_client


def test_root_returns_welcome_message(client):
    response = client.get("/")
    assert response.status_code == 200
    body = response.get_data(as_text=True)
    assert body.startswith("Welcome to the Flask app! The current time is: ")


def test_post_data_inserts_json_object(client, monkeypatch):
    mock_collection = MagicMock()
    monkeypatch.setattr(flask_module, "collection", mock_collection)

    payload = {"sampleKey": "sampleValue"}
    response = client.post("/data", json=payload)

    assert response.status_code == 201
    assert response.get_json() == {"status": "Data inserted"}
    mock_collection.insert_one.assert_called_once_with(payload)


def test_get_data_returns_list_without_id(client, monkeypatch):
    mock_collection = MagicMock()
    mock_collection.find.return_value = [{"sampleKey": "sampleValue"}]
    monkeypatch.setattr(flask_module, "collection", mock_collection)

    response = client.get("/data")

    assert response.status_code == 200
    assert response.get_json() == [{"sampleKey": "sampleValue"}]
    mock_collection.find.assert_called_once_with({}, {"_id": 0})


def test_post_data_rejects_invalid_json(client):
    response = client.post(
        "/data",
        data="{invalid-json",
        content_type="application/json",
    )
    assert response.status_code == 400
    assert "error" in response.get_json()


@pytest.mark.parametrize("bad_payload", [[1, 2, 3], "just-a-string", 42, True])
def test_post_data_rejects_non_object_json(client, bad_payload):
    response = client.post("/data", json=bad_payload)
    assert response.status_code == 400
    assert "error" in response.get_json()


def test_post_data_handles_db_failure(client, monkeypatch):
    mock_collection = MagicMock()
    mock_collection.insert_one.side_effect = PyMongoError("connection lost")
    monkeypatch.setattr(flask_module, "collection", mock_collection)

    response = client.post("/data", json={"key": "val"})

    assert response.status_code == 503
    assert response.get_json() == {"error": "Database unavailable"}


def test_get_data_handles_db_failure(client, monkeypatch):
    mock_collection = MagicMock()
    mock_collection.find.side_effect = PyMongoError("connection lost")
    monkeypatch.setattr(flask_module, "collection", mock_collection)

    response = client.get("/data")

    assert response.status_code == 503
    assert response.get_json() == {"error": "Database unavailable"}


def test_healthz_returns_ok(client):
    response = client.get("/healthz")
    assert response.status_code == 200
    assert response.get_json() == {"status": "ok"}


def test_readyz_returns_ready_when_db_responds(client, monkeypatch):
    mock_db = MagicMock()
    monkeypatch.setattr(flask_module, "db", mock_db)

    response = client.get("/readyz")

    assert response.status_code == 200
    assert response.get_json() == {"status": "ready"}
    mock_db.command.assert_called_once_with("ping")


def test_readyz_returns_503_when_db_unavailable(client, monkeypatch):
    mock_db = MagicMock()
    mock_db.command.side_effect = PyMongoError("auth failed")
    monkeypatch.setattr(flask_module, "db", mock_db)

    response = client.get("/readyz")

    assert response.status_code == 503
    assert response.get_json() == {"status": "unavailable"}
