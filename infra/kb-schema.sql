-- Nöbetçi knowledge base (RAG) schema
-- Requires the pgvector image (pgvector/pgvector:pg16) instead of plain postgres.
-- Run once, as the database owner:
--   docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d nobetci -f /path/to/kb-schema.sql'

CREATE EXTENSION IF NOT EXISTS vector;

-- One row per uploaded document. sha256 makes re-uploads a no-op.
CREATE TABLE IF NOT EXISTS kb_documents (
  doc_id   uuid PRIMARY KEY,
  name     text        NOT NULL,
  sha256   text        NOT NULL UNIQUE,
  chunks   int         NOT NULL,
  added_at timestamptz NOT NULL DEFAULT now()
);

-- Chunks with 768-dim Gemini embeddings (gemini-embedding-001, outputDimensionality 768).
-- Deleting a document removes its chunks.
CREATE TABLE IF NOT EXISTS kb_chunks (
  id          bigserial PRIMARY KEY,
  doc_id      uuid NOT NULL REFERENCES kb_documents(doc_id) ON DELETE CASCADE,
  chunk_index int  NOT NULL,
  content     text NOT NULL,
  embedding   vector(768) NOT NULL
);

CREATE INDEX IF NOT EXISTS kb_chunks_embedding_hnsw
  ON kb_chunks USING hnsw (embedding vector_cosine_ops);

-- The n8n Postgres credential should use a separate, non-owner role
-- with only the rights it needs:
--   GRANT SELECT, INSERT ON kb_documents, kb_chunks TO <app_role>;
--   GRANT USAGE ON SEQUENCE kb_chunks_id_seq TO <app_role>;
-- Deleting documents is done by hand, by the owner, not by the agent.
