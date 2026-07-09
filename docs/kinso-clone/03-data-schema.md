# Data Schema — Unified Inbox (Kinso.ai clone)

> Output (3) of 4. Canonical schema for the build. The Prisma model block below is
> mirrored verbatim in `packages/db/prisma/schema.prisma`; the raw SQL is mirrored in
> `packages/db/prisma/migrations/0001_init_pgvector/migration.sql`. Those two files are
> the source of truth; this doc is the annotated companion.

## 2. Definitive Data Schema (Prisma + pgvector)

> pgvector columns and the RLS/HNSW index are raw SQL (Prisma doesn't model `halfvec`/HNSW natively) — shown after the Prisma block as a migration. Times are `DateTime @db.Timestamptz`.

```prisma
// schema.prisma
generator client { provider = "prisma-client-js" }
datasource db {
  provider   = "postgresql"
  url        = env("DATABASE_URL")
  extensions = [vector, pg_trgm]
}

enum ConnectorType   { gmail slack whatsapp linkedin instagram }
enum AccountStatus   { active needs_reauth revoked disabled }
enum Direction       { inbound outbound }
enum MessageState    { received sent sending failed draft deleted }
enum DraftState      { generating ready editing sending sent ignored failed }
enum PriorityBand    { urgent important fyi low }
enum IdentityType    { email slack_user phone linkedin_urn instagram_id }
enum DeliveryStatus  { queued sent delivered read failed }

// ─────────────────────────── Tenancy / identity ───────────────────────────
model User {
  id            String   @id @default(uuid())
  email         String   @unique
  displayName   String?
  timezone      String   @default("UTC")   // drives per-user briefing cron
  styleOptIn    Boolean  @default(false)    // tone-matching consent (explicit, revocable)
  createdAt     DateTime @default(now())
  updatedAt     DateTime @updatedAt

  accounts      ConnectedAccount[]
  threads       Thread[]
  messages      Message[]
  contacts      Contact[]
  drafts        Draft[]
  briefings     Briefing[]
  topics        Topic[]
  styleProfile  StyleProfile?
}

model ConnectedAccount {
  id             String        @id @default(uuid())
  userId         String
  user           User          @relation(fields: [userId], references: [id], onDelete: Cascade)
  connector      ConnectorType
  externalId     String        // gmail address, slack team+user, etc.
  displayName    String?
  status         AccountStatus @default(active)
  scopes         String[]
  // Gmail restricted-scope compliance bookkeeping:
  verifiedRestrictedScope Boolean @default(false)
  createdAt      DateTime      @default(now())
  updatedAt      DateTime      @updatedAt

  token          OAuthToken?
  syncState      SyncState?
  messages       Message[]
  threads        Thread[]

  @@unique([userId, connector, externalId])
  @@index([status])
}

// ─────────────────── OAuth token storage (envelope-encrypted) ──────────────
model OAuthToken {
  id               String   @id @default(uuid())
  accountId        String   @unique
  account          ConnectedAccount @relation(fields: [accountId], references: [id], onDelete: Cascade)
  connector        ConnectorType
  ciphertext       Bytes    // AES-256-GCM( {accessToken, refreshToken, idToken?} )
  iv               Bytes
  authTag          Bytes
  encryptedDek     Bytes    // KMS-wrapped 256-bit data key (per record)
  kmsKeyId         String
  keyVersion       Int      @default(1)
  scopes           String[]
  accessExpiresAt  DateTime?
  refreshExpiresAt DateTime?
  status           String   @default("active") // active|needs_reauth|revoked
  rotatedAt        DateTime?
  createdAt        DateTime @default(now())
  updatedAt        DateTime @updatedAt
}

// ─────────────────────────── Sync cursors ───────────────────────────
model SyncState {
  id             String   @id @default(uuid())
  accountId      String   @unique
  account        ConnectedAccount @relation(fields: [accountId], references: [id], onDelete: Cascade)
  cursor         String?  // Gmail lastHistoryId, Slack ts, LinkedIn urn/ts
  watchExpiresAt DateTime?  // Gmail users.watch expiry (renew daily)
  backfillDone   Boolean  @default(false)
  lastSyncAt     DateTime?
  updatedAt      DateTime @updatedAt
}

// ─────────────────────────── Contacts (identity graph) ───────────────────────────
model Contact {
  id           String   @id @default(uuid())
  userId       String
  user         User     @relation(fields: [userId], references: [id], onDelete: Cascade)
  displayName  String?
  isVip        Boolean  @default(false)
  priorReplyRate Float? // fed into deterministic sender_importance
  avatarUrl    String?
  createdAt    DateTime @default(now())
  updatedAt    DateTime @updatedAt

  identities   ContactIdentity[]
  participants Participant[]
  memory       ContactMemory?

  @@index([userId, isVip])
}

model ContactIdentity {
  id           String       @id @default(uuid())
  contactId    String
  contact      Contact      @relation(fields: [contactId], references: [id], onDelete: Cascade)
  identityType IdentityType
  handle       String       // canonical: email / Uxxx / E.164 / urn / ig id
  @@unique([identityType, handle])   // one identity → one contact
  @@index([contactId])
}

model ContactMemory {
  id          String   @id @default(uuid())
  contactId   String   @unique
  contact     Contact  @relation(fields: [contactId], references: [id], onDelete: Cascade)
  summary     String   // rolling, self-compacting, token-bounded
  openLoops   Json     // unanswered questions, commitments either side
  tone        String?  // relationship register for draft matching
  lastEventAt DateTime?
  updatedAt   DateTime @updatedAt
}

// ─────────────────────────── Threads & Messages ───────────────────────────
model Thread {
  id                String   @id @default(uuid())
  userId            String
  user              User     @relation(fields: [userId], references: [id], onDelete: Cascade)
  accountId         String
  account           ConnectedAccount @relation(fields: [accountId], references: [id], onDelete: Cascade)
  connector         ConnectorType
  externalThreadId  String   // Gmail threadId, Slack channel/thread_ts
  subject           String?
  lastMessageAt     DateTime?
  priorityScore     Int      @default(0)  // 0..100, denormalized max of member messages
  band              PriorityBand @default(low)
  isRead            Boolean  @default(false)
  createdAt         DateTime @default(now())
  updatedAt         DateTime @updatedAt

  messages          Message[]
  drafts            Draft[]

  @@unique([accountId, connector, externalThreadId])
  @@index([userId, band, priorityScore(sort: Desc), lastMessageAt(sort: Desc)])
}

model Message {
  id                   String        @id @default(uuid()) // ULID at app layer
  userId               String
  user                 User          @relation(fields: [userId], references: [id], onDelete: Cascade)
  accountId            String
  account              ConnectedAccount @relation(fields: [accountId], references: [id], onDelete: Cascade)
  connector            ConnectorType
  externalId           String        // Gmail msg id, Slack ts, WA wamid
  externalThreadId     String
  dedupeKey            String        // connector-scoped natural key
  threadId             String
  thread               Thread        @relation(fields: [threadId], references: [id], onDelete: Cascade)

  inReplyToExternalId  String?
  references           String[]

  direction            Direction
  state                MessageState  @default(received)

  subject              String?
  bodyText             String        // canonical plaintext (always populated)
  bodyHtml             String?       // sanitized
  snippet              String

  sentAt               DateTime      // provider truth; ordering source
  receivedAt           DateTime      @default(now())
  precision            String        @default("second") // second|millisecond

  // classification (see AI layer)
  topicId              String?
  topic                Topic?        @relation(fields: [topicId], references: [id])
  dynamicTags          String[]      // Layer-B proposals (governed)
  isRead               Boolean       @default(false)
  isStarred            Boolean       @default(false)
  labels               String[]      // normalized: inbox/unread/starred/archived/spam/trash
  priorityScore        Int           @default(0)
  prioritySignals      Json?         // persisted signal vector → explainable/reproducible
  reactions            Json?

  rawStorageKey        String?       // object-store pointer to untouched provider payload
  rawHash              String
  normalizerVersion    Int           @default(1)

  editedAt             DateTime?
  createdAt            DateTime      @default(now())
  updatedAt            DateTime      @updatedAt

  participants         Participant[]
  attachments          Attachment[]
  delivery             DeliveryState?
  embedding            MessageEmbedding?

  @@unique([accountId, connector, dedupeKey])   // THE idempotency backstop
  @@index([threadId, sentAt])
  @@index([userId, priorityScore(sort: Desc)])
  @@index([userId, sentAt(sort: Desc)])
}

model Participant {
  id           String       @id @default(uuid())
  messageId    String
  message      Message      @relation(fields: [messageId], references: [id], onDelete: Cascade)
  role         String       // from|to|cc|bcc
  displayName  String?
  handle       String
  identityType IdentityType
  contactId    String?
  contact      Contact?     @relation(fields: [contactId], references: [id])
  @@index([messageId])
  @@index([handle])
}

model Attachment {
  id              String  @id @default(uuid())
  messageId       String
  message         Message @relation(fields: [messageId], references: [id], onDelete: Cascade)
  filename        String?
  mimeType        String
  sizeBytes       Int?
  storageKey      String? // set once bytes fetched
  externalRef     String? // provider media/blob id for lazy fetch (WA media expires ~5m)
  inlineContentId String?
  isInline        Boolean @default(false)
  @@index([messageId])
}

model DeliveryState {
  id          String         @id @default(uuid())
  messageId   String         @unique
  message     Message        @relation(fields: [messageId], references: [id], onDelete: Cascade)
  status      DeliveryStatus @default(queued)
  providerMsgId String?
  error       String?
  updatedAt   DateTime       @updatedAt
}

// ─────────────────────────── Topics / Labels ───────────────────────────
model Topic {
  id        String   @id @default(uuid())
  userId    String
  user      User     @relation(fields: [userId], references: [id], onDelete: Cascade)
  // Layer A fixed enum stored as key; Layer B promoted tags share this table with layer='dynamic'
  key       String   // e.g. 'sales_lead' | 'project:atlas-migration'
  label     String
  layer     String   @default("fixed") // fixed|dynamic
  version   Int      @default(1)
  active    Boolean  @default(true)
  createdAt DateTime @default(now())
  messages  Message[]
  @@unique([userId, key])
  @@index([userId, layer, active])
}

// ─────────────────────────── Drafts ───────────────────────────
model Draft {
  id            String     @id @default(uuid())
  userId        String
  user          User       @relation(fields: [userId], references: [id], onDelete: Cascade)
  threadId      String
  thread        Thread     @relation(fields: [threadId], references: [id], onDelete: Cascade)
  state         DraftState @default(generating)
  bodyText      String     @default("")
  editedText    String?    // captured on "edit then send" — highest-value training signal
  model         String     // claude-sonnet-5 | claude-opus-4-8 | fallback claude-haiku-4-5
  recipientType String?    // external_client|internal|vendor|personal
  factCheckWarnings Json?   // Haiku verification-pass hits
  idempotencyKey String    @unique
  createdAt     DateTime   @default(now())
  updatedAt     DateTime   @updatedAt
  @@index([userId, state])
}

// ─────────────────────────── Style profile (tone matching) ───────────────────────────
model StyleProfile {
  id            String   @id @default(uuid())
  userId        String   @unique
  user          User     @relation(fields: [userId], references: [id], onDelete: Cascade)
  styleGuide    Json     // human-readable card: greetings, register_map, signature_phrases…
  builtFromCount Int     @default(0)
  builtAt       DateTime?
  updatedAt     DateTime @updatedAt
  // exemplar sent-message vectors live in MessageEmbedding (kind='sent_exemplar')
}

// ─────────────────────────── Briefing ───────────────────────────
model Briefing {
  id         String   @id @default(uuid())
  userId     String
  user       User     @relation(fields: [userId], references: [id], onDelete: Cascade)
  forDate    DateTime @db.Date
  bodyMd     String   // streamed Sonnet prose
  itemRefs   Json     // [{messageId, section, carriedOver}] — dedupe vs yesterday
  createdAt  DateTime @default(now())
  @@unique([userId, forDate])
}

// ─────────────────────────── Vector store (pgvector) ───────────────────────────
// Managed via raw SQL below; Prisma sees it as an opaque model for relations.
model MessageEmbedding {
  id               String   @id @default(uuid())
  messageId        String   @unique
  message          Message  @relation(fields: [messageId], references: [id], onDelete: Cascade)
  userId           String   // == tenant key for RLS
  chunkIndex       Int      @default(0)
  kind             String   @default("message") // message|thread_rollup|sent_exemplar
  embeddingModel   String
  embeddingVersion Int
  dim              Int
  rawText          String   // for rerank + snippet
  // embedding halfvec(1024) + content_tsv tsvector added via raw migration
}
```

**Raw migration (pgvector + FTS + RLS + indexes):**

```sql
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
```

**Schema consistency notes:** `dedupeKey` unique per `(accountId, connector)` is the durable dedupe under at-least-once webhooks; `sentAt` (not `receivedAt`) orders within a thread; `prioritySignals` is persisted so any score is reproducible; `MessageEmbedding.userId` is the RLS tenant key and is redundantly stored (not joined) so the index scan can push the predicate down.

---
