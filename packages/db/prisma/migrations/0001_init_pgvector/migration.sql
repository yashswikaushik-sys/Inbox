-- vector + lexical columns not expressible in Prisma
ALTER TABLE "MessageEmbedding" ADD COLUMN embedding halfvec(1024);
ALTER TABLE "MessageEmbedding" ADD COLUMN content_tsv tsvector
  GENERATED ALWAYS AS (to_tsvector('simple', "rawText")) STORED;

-- ANN + lexical indexes
CREATE INDEX me_embedding_hnsw ON "MessageEmbedding"
  USING hnsw (embedding halfvec_cosine_ops) WITH (m = 16, ef_construction = 64);
CREATE INDEX me_tsv_gin ON "MessageEmbedding" USING gin (content_tsv);
CREATE INDEX me_tenant ON "MessageEmbedding" ("userId", kind, "embeddingVersion");

-- Defense-in-depth tenant isolation: RLS backstop
ALTER TABLE "MessageEmbedding" ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON "MessageEmbedding"
  USING ("userId" = current_setting('app.user_id')::uuid);
-- set app.user_id per connection from the auth layer; client NEVER supplies tenancy.

-- Partition hot path by tenant hash (optional at MVP; lever for scale).
