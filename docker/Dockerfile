FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
        git \
        zip \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ENV PLATFORMIO_CORE_DIR=/data/.platformio
RUN pip install --no-cache-dir platformio pyelftools pyserial requests
