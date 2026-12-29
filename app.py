from datetime import datetime
import os
from flask import Flask, jsonify, request
from pymongo import MongoClient
from pymongo.errors import PyMongoError

app = Flask(__name__)

# Reuse a single MongoClient across requests; PyMongo manages connection pooling internally.
MONGODB_URI = os.environ.get("MONGODB_URI", "mongodb://localhost:27017/")
client = MongoClient(MONGODB_URI, serverSelectionTimeoutMS=3000, connectTimeoutMS=3000)
db = client.flask_db
collection = db.data


@app.route("/", methods=["GET"])
def index():
    """Return the required welcome message with the current server time."""
    return f"Welcome to the Flask app! The current time is: {datetime.now()}", 200


@app.route("/data", methods=["GET", "POST"])
def data():
    """Insert a JSON object (POST) or retrieve all stored documents without _id (GET)."""
    if request.method == "POST":
        payload = request.get_json(silent=True)
        if not isinstance(payload, dict):
            return jsonify({"error": "Request body must be a valid JSON object"}), 400

        try:
            # Pass a copy so PyMongo's in-place _id mutation does not alter the input dict.
            collection.insert_one(dict(payload))
            return jsonify({"status": "Data inserted"}), 201
        except PyMongoError as exc:
            app.logger.error("MongoDB insert failed: %s", type(exc).__name__)
            return jsonify({"error": "Database unavailable"}), 503

    try:
        documents = list(collection.find({}, {"_id": 0}))
        return jsonify(documents), 200
    except PyMongoError as exc:
        app.logger.error("MongoDB query failed: %s", type(exc).__name__)
        return jsonify({"error": "Database unavailable"}), 503


@app.route("/healthz", methods=["GET"])
def healthz():
    """Lightweight process liveness probe."""
    return jsonify({"status": "ok"}), 200


@app.route("/readyz", methods=["GET"])
def readyz():
    """Readiness probe verifying authenticated connectivity to flask_db."""
    try:
        db.command("ping")
        return jsonify({"status": "ready"}), 200
    except PyMongoError as exc:
        app.logger.error("MongoDB readiness ping failed: %s", type(exc).__name__)
        return jsonify({"status": "unavailable"}), 503


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000, debug=False)
