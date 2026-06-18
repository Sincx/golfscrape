# LLM Wiki Architecture

A Claude-powered wiki that stores knowledge in Anthropic Memory Stores, answers
queries through a persistent Managed Agent, and activates Skills on demand.

---

## High-Level Design

```
Browser / CLI client
       │
       ▼
  Sinatra Web App  (wiki/app.rb)
       │
  ┌────┴────────────────────────────────┐
  │  REST API layer  (wiki/routes/)     │
  └────┬────────────────────────────────┘
       │
  ┌────▼────────────────────────────────┐
  │  WikiAgent  (wiki/agent.rb)         │  ← pre-created Managed Agent
  │  • model: claude-opus-4-8           │
  │  • tools: agent_toolset_20260401    │
  │  • skills: xlsx, docx, custom ...   │
  └────┬────────────────────────────────┘
       │
  ┌────▼──────────────┐  ┌──────────────────────┐
  │  Memory Store      │  │  Skill Registry       │
  │  (ContentStore)    │  │  (SkillRunner)        │
  │  wiki/content_     │  │  wiki/skill_runner.rb │
  │  store.rb          │  └──────────────────────┘
  └───────────────────┘
```

---

## Data Flow

### Reading a wiki page
```
GET /wiki/:topic/:page
  → ContentStore#fetch(topic, page)
  → memory_stores.memories.retrieve(id)
  → render Markdown → HTML
```

### Writing / updating a wiki page
```
PUT /wiki/:topic/:page  { content, author }
  → ContentStore#upsert(topic, page, content)
  → memories.update or memories.create
  → returns updated page + version id
```

### Asking a question (RAG)
```
POST /wiki/ask  { question, context_pages? }
  → WikiAgent#ask(question)
    → sessions.create(agent=WIKI_AGENT_ID, ...)
    → attach relevant memory_store(s)
    → send user.message event
    → stream agent.message events back to client via SSE
  → session archived on turn end
```

### Activating a skill
```
POST /wiki/skills/:skill_name  { input, page_context? }
  → SkillRunner#run(skill_name, input, page_context)
    → sessions.create(agent=WIKI_AGENT_ID, environment_id=...)
    → attach memory_store with relevant pages
    → send user.define_outcome or user.message
    → stream events → SSE to client
  → output files (if any) fetched via files.list(scope_id: session.id)
```

---

## Components

### ContentStore (`wiki/content_store.rb`)
Wraps the Anthropic Memory Stores API.

- One Memory Store per topic namespace (e.g. `golfscrape/`, `claude-api/`)
- Paths follow `/pages/<slug>.md`
- Optimistic concurrency via `precondition: {type: content_sha256, ...}`
- Audit trail via memory versions (never deleted; redact on GDPR request)

### WikiAgent (`wiki/agent.rb`)
A long-lived Managed Agent created once at boot / deploy.

- Created via `client.beta.agents.create` (stored in ENV/DB)
- Skills: prebuilt `xlsx`, `docx`, `pdf` + custom per-domain skills
- Tools: full `agent_toolset_20260401` (bash, read, write, web_search, ...)
- Sessions are ephemeral (created per-request, archived after turn ends)
- Environment: `cloud`, `unrestricted` networking for web_search

### SkillRunner (`wiki/skill_runner.rb`)
Activates registered skills through Managed Agent sessions.

- Skill definitions live in `wiki/skills/` as YAML manifests
- Each manifest declares: name, description, input_schema, system_addendum
- `SkillRunner#list` enumerates available skills
- `SkillRunner#run` creates a session, fires the skill, streams results

### Web App (`wiki/app.rb`)
Sinatra-based HTTP server.

Routes:
```
GET    /wiki/:topic/:page          → render page
GET    /wiki/:topic                → list pages in topic
POST   /wiki/:topic/:page          → create page
PUT    /wiki/:topic/:page          → update page
DELETE /wiki/:topic/:page          → mark page deleted (soft)
GET    /wiki/versions/:topic/:page → version history
POST   /wiki/ask                   → SSE stream: LLM answer
GET    /wiki/skills                → list available skills
POST   /wiki/skills/:skill         → SSE stream: skill output
```

### Setup Script (`wiki/setup.rb`)
Run once to provision long-lived cloud resources.

1. Create WikiAgent → persist `WIKI_AGENT_ID`
2. Create Environment  → persist `WIKI_ENV_ID`
3. Create Memory Store(s) → persist `WIKI_STORE_ID`

---

## Environment Variables
```
ANTHROPIC_API_KEY      – Anthropic API key
WIKI_AGENT_ID          – persisted agent ID (set by setup.rb)
WIKI_ENV_ID            – persisted environment ID (set by setup.rb)
WIKI_STORE_ID          – default memory store ID (set by setup.rb)
```

---

## Technology Choices

| Layer          | Choice                             | Why                                      |
|----------------|------------------------------------|------------------------------------------|
| LLM API        | Anthropic `claude-opus-4-8`        | Best reasoning + long context            |
| Agent surface  | Managed Agents (sessions/events)   | Server-managed loop, SSE streaming       |
| Knowledge base | Anthropic Memory Stores            | Native versioning, agent-readable mounts |
| Skill delivery | Managed Agent Skills API           | Progressive disclosure in context        |
| Web framework  | Sinatra                            | Lightweight, matches existing Ruby gem   |
| Streaming      | SSE (`text/event-stream`)          | Browser-native, no extra deps            |
