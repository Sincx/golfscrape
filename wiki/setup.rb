#!/usr/bin/env ruby
# Run once to provision long-lived Anthropic resources.
# Persists IDs to .wiki_env which the app loads at boot.
#
# Usage:
#   ANTHROPIC_API_KEY=... ruby wiki/setup.rb

require "anthropic"
require "json"

ENV_FILE = File.join(__dir__, ".wiki_env")

client = Anthropic::Client.new

puts "Creating Wiki Environment..."
env = client.beta.environments.create(
  name: "llm-wiki-env",
  config: {
    type: "cloud",
    networking: { type: "unrestricted" }
  }
)
puts "  env_id: #{env.id}"

puts "Creating Wiki Agent..."
agent = client.beta.agents.create(
  name: "LLM Wiki Agent",
  model: :"claude-opus-4-8",
  description: "Answers questions, writes pages, and activates skills for the LLM wiki.",
  system: <<~SYSTEM,
    You are the LLM Wiki agent. Your workspace is a living knowledge base.

    Responsibilities:
    1. Answer questions using content from the attached memory stores.
    2. Create or update wiki pages when the operator requests it.
    3. Activate skills when directed (xlsx export, docx generation, etc.).
    4. Cite the source page path for every factual claim.

    When writing pages: use plain Markdown, keep paragraphs short,
    add a YAML front-matter block with `title`, `tags`, and `updated_at`.
    When answering questions: lead with a direct answer, then cite sources.
  SYSTEM
  tools: [{ type: "agent_toolset_20260401" }],
  skills: [
    { type: "anthropic", skill_id: "xlsx" },
    { type: "anthropic", skill_id: "docx" },
    { type: "anthropic", skill_id: "pdf" }
  ]
)
puts "  agent_id: #{agent.id}"

puts "Creating default Memory Store..."
store = client.beta.memory_stores.create(
  name: "llm-wiki-content",
  description: "Wiki pages in Markdown. Paths: /pages/<topic>/<slug>.md"
)
puts "  store_id: #{store.id}"

ids = {
  WIKI_ENV_ID:   env.id,
  WIKI_AGENT_ID: agent.id,
  WIKI_STORE_ID: store.id
}

File.write(ENV_FILE, ids.map { |k, v| "#{k}=#{v}" }.join("\n") + "\n")
puts "\nWrote #{ENV_FILE}"
puts "Add these to your environment before starting the server."
