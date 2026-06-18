require "anthropic"

# Wraps the Anthropic Memory Stores API to provide simple CRUD on wiki pages.
#
# Pages are stored at paths like:
#   /pages/<topic>/<slug>.md
#
# Memory versions give a full audit trail; redact via #redact_version.
class ContentStore
  PAGE_PREFIX = "/pages/"

  def initialize(client:, store_id:)
    @client   = client
    @store_id = store_id
  end

  # Returns { path:, content:, version_id:, sha256: } or nil.
  def fetch(topic, slug)
    path = page_path(topic, slug)
    mem  = find_memory(path)
    return nil unless mem

    {
      path:       mem.path,
      content:    mem.content,
      version_id: mem.id,
      sha256:     mem.content_sha256
    }
  end

  # Returns all page metadata under a topic (no content by default).
  def list(topic)
    prefix = "#{PAGE_PREFIX}#{topic}/"
    @client.beta.memory_stores.memories.list(@store_id, path_prefix: prefix)
           .select { |m| m.type == "memory" }
           .map { |m| { path: m.path, size: m.content_size_bytes } }
  end

  # Creates a new page. Raises if slug already exists under topic.
  def create(topic, slug, content)
    @client.beta.memory_stores.memories.create(
      @store_id,
      path:    page_path(topic, slug),
      content: content
    )
  end

  # Creates or updates a page. Uses optimistic concurrency when page exists.
  def upsert(topic, slug, content)
    existing = find_memory(page_path(topic, slug))
    if existing
      @client.beta.memory_stores.memories.update(
        existing.id,
        memory_store_id: @store_id,
        content:         content,
        precondition:    { type: "content_sha256", content_sha256: existing.content_sha256 }
      )
    else
      create(topic, slug, content)
    end
  end

  # Soft-deletes a page by overwriting content with a tombstone marker.
  def delete(topic, slug)
    existing = find_memory(page_path(topic, slug))
    return false unless existing

    @client.beta.memory_stores.memories.update(
      existing.id,
      memory_store_id: @store_id,
      content: "_This page was deleted._\n",
      precondition: { type: "content_sha256", content_sha256: existing.content_sha256 }
    )
    true
  end

  # Returns version history for a page (newest first).
  def versions(topic, slug)
    mem = find_memory(page_path(topic, slug))
    return [] unless mem

    @client.beta.memory_stores.memory_versions
           .list(@store_id, memory_id: mem.id)
           .map { |v| { id: v.id, operation: v.operation, created_at: v.created_at } }
  end

  # Redacts a specific version (GDPR / secret leak).
  def redact_version(version_id)
    @client.beta.memory_stores.memory_versions.redact(version_id, memory_store_id: @store_id)
  end

  private

  def page_path(topic, slug)
    "#{PAGE_PREFIX}#{topic}/#{slug}.md"
  end

  def find_memory(path)
    @client.beta.memory_stores.memories
           .list(@store_id, path_prefix: path, view: "full")
           .find { |m| m.type == "memory" && m.path == path }
  end
end
