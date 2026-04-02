"""
Production-Grade ML Prediction API
Loads model artifacts from S3 on startup and serves predictions via FastAPI.
"""

from fastapi import FastAPI
from fastapi.responses import JSONResponse
import boto3
import os
from contextlib import asynccontextmanager

# ── Configuration ──
MODEL_DATA = {}
BUCKET_NAME = os.getenv("BUCKET_NAME", "model-weights-and-general-purpose")
FILE_KEY = "message.txt"


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Load model artifacts from S3 on startup, cleanup on shutdown."""
    print(f"Connecting to S3 to download '{FILE_KEY}' from '{BUCKET_NAME}'...")
    s3 = boto3.client("s3")

    local_file_path = "/tmp/message.txt"
    s3.download_file(BUCKET_NAME, FILE_KEY, local_file_path)

    with open(local_file_path, "r") as f:
        MODEL_DATA["message"] = f.read().strip()
    print("Model loaded successfully into memory!")

    yield

    MODEL_DATA.clear()
    print("Model data cleared. Shutdown complete.")


app = FastAPI(
    title="ML Prediction API",
    description="Production-grade ML Model API served via AWS Fargate",
    version="0.0.1",
    lifespan=lifespan,
)


@app.get("/predict")
async def predict():
    """Return the loaded model prediction."""
    return {"status": "success", "prediction": MODEL_DATA.get("message")}


@app.get("/health")
async def health():
    """Health check endpoint for ALB target group."""
    if MODEL_DATA.get("message"):
        return {"status": "healthy"}
    return JSONResponse(status_code=503, content={"status": "unhealthy"})
