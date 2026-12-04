FROM python:3.13-slim AS runtime

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Pick up Debian security fixes released after the base image was built
RUN apt-get update && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/* \
 && addgroup --system app && adduser --system --ingroup app app

COPY requirements.txt .
# Newer pip also replaces the copies of urllib3/msgpack/setuptools it bundles
RUN pip install --no-cache-dir --disable-pip-version-check --root-user-action=ignore --upgrade pip==26.3
RUN pip install --no-cache-dir --disable-pip-version-check --root-user-action=ignore -r requirements.txt

COPY app ./app
RUN mkdir -p /app/uploads && chown app:app /app/uploads
USER app

EXPOSE 8010

HEALTHCHECK --interval=10s --timeout=5s --retries=12 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8010/health/live', timeout=3)"

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8010"]
