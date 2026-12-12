# Build from the repository root:  docker build -f backend/Dockerfile -t rsai-backend .
FROM python:3.12-slim
WORKDIR /srv
COPY backend/requirements.txt backend/requirements.txt
RUN pip install --no-cache-dir -r backend/requirements.txt
COPY shared shared
COPY web web
COPY scripts/fetch_web_assets.py scripts/fetch_web_assets.py
RUN python3 scripts/fetch_web_assets.py /srv/web
COPY backend backend
WORKDIR /srv/backend
ENV PORT=8080
EXPOSE 8080
CMD ["sh", "-c", "uvicorn rsai_backend.app:app --host 0.0.0.0 --port ${PORT}"]
