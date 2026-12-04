# Same Python version the Jenkins tests run on.
FROM python:3.13-slim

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

COPY . .
RUN mkdir -p /app/uploads && chown app:app /app/uploads
USER app

EXPOSE 8000

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
