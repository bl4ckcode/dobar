# syntax=docker/dockerfile:1.4
# Use an official Python runtime as a parent image
FROM python:3.11-slim

# Set workdir inside container
WORKDIR /app

# Install system dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    git \
    libpq-dev \
    ca-certificates \
    openssl \
    && rm -rf /var/lib/apt/lists/*

# Ensure CA store exists and is up to date
RUN update-ca-certificates

# Install Python dependencies before copying the code, so code-only changes reuse this layer.
# pip does not recover from a download cut off midway, so retry the whole command; the cache
# mount keeps finished downloads between attempts and builds, outside the image.
COPY requirements.txt .
RUN --mount=type=cache,target=/root/.cache/pip \
    for attempt in 1 2 3 4 5; do \
        pip install --timeout 60 --retries 10 -r requirements.txt && exit 0; \
        echo "pip install failed (attempt $attempt of 5)" >&2; \
        sleep $((attempt * 5)); \
    done; \
    exit 1

# TODO: When dobar-payment-engine is ready, uncomment below:
# RUN --mount=type=secret,id=GITHUB_TOKEN \
#     GITHUB_TOKEN=$(cat /run/secrets/GITHUB_TOKEN) && \
#     pip install --no-cache-dir "dobar-payment-engine @ git+https://${GITHUB_TOKEN}@github.com/bl4ckcode/dobar-payment-engine.git@main"

# Copy application code
COPY . .

# Expose port
EXPOSE 8080

# Environment hint: pymongo/motor can rely on certifi; disabling OCSP checks helps in some container networks
ENV PYTHONHTTPSVERIFY=1 \
    PYMONGO_DISABLE_OCSP_ENDPOINT_CHECK=true

# Run FastAPI app using uvicorn
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8080"]