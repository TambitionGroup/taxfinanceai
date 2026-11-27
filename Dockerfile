# Reproducible local image (B-01). Not executed in Sprint 01: the development
# workspace could not reach Docker Hub (see evidence/ENVIRONMENT.md).
FROM python:3.12-slim-bookworm
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
RUN apt-get update && apt-get install -y --no-install-recommends postgresql-client \
    && rm -rf /var/lib/apt/lists/* && useradd --create-home --uid 10001 tfai
WORKDIR /app
COPY requirements.lock .
RUN pip install --no-cache-dir --require-hashes -r requirements.lock
# Explicit product paths only (S01R-03); .dockerignore is deny-all with the same allowlist.
COPY --chown=tfai:tfai manage.py ./
COPY --chown=tfai:tfai api ./api
COPY --chown=tfai:tfai banking ./banking
COPY --chown=tfai:tfai core ./core
COPY --chown=tfai:tfai exceptions ./exceptions
COPY --chown=tfai:tfai ledger ./ledger
COPY --chown=tfai:tfai proposals ./proposals
COPY --chown=tfai:tfai skills ./skills
COPY --chown=tfai:tfai sources ./sources
COPY --chown=tfai:tfai tenancy ./tenancy
COPY --chown=tfai:tfai tfai_site ./tfai_site
COPY --chown=tfai:tfai workpapers ./workpapers
COPY --chown=tfai:tfai delivery ./delivery
COPY --chown=tfai:tfai operations ./operations
COPY --chown=tfai:tfai workspace ./workspace
# S02R-04: blob store on a dedicated volume outside the application tree, owned by the
# non-root runtime user (a new named volume inherits this ownership on first mount).
RUN mkdir -p /app/var/blobs && chown -R tfai:tfai /app/var && chmod 750 /app/var /app/var/blobs
ENV TFAI_BLOB_ROOT=/app/var/blobs
USER tfai
EXPOSE 8000
CMD ["python", "manage.py", "runserver", "0.0.0.0:8000", "--noreload"]
