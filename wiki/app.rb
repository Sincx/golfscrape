require "sinatra"
require "sinatra/json"
require "anthropic"
require_relative "content_store"
require_relative "agent"
require_relative "skill_runner"

# Load persisted resource IDs from setup.rb output or environment.
ENV_FILE = File.join(__dir__, ".wiki_env")
if File.exist?(ENV_FILE)
  File.readlines(ENV_FILE).each do |line|
    k, v = line.strip.split("=", 2)
    ENV[k] ||= v if k && v
  end
end

CLIENT    = Anthropic::Client.new
STORE     = ContentStore.new(client: CLIENT, store_id: ENV.fetch("WIKI_STORE_ID"))
WIKI_AGENT = WikiAgent.new(
  client:   CLIENT,
  agent_id: ENV.fetch("WIKI_AGENT_ID"),
  env_id:   ENV.fetch("WIKI_ENV_ID"),
  store_id: ENV.fetch("WIKI_STORE_ID")
)
SKILLS    = SkillRunner.new(agent: WIKI_AGENT, client: CLIENT)

# ─── Page CRUD ────────────────────────────────────────────────────────────────

get "/wiki/:topic" do
  json STORE.list(params[:topic])
end

get "/wiki/:topic/:page" do
  page = STORE.fetch(params[:topic], params[:page])
  halt 404, json(error: "Page not found") unless page
  json page
end

post "/wiki/:topic/:page" do
  body  = JSON.parse(request.body.read)
  result = STORE.create(params[:topic], params[:page], body.fetch("content"))
  status 201
  json result
end

put "/wiki/:topic/:page" do
  body   = JSON.parse(request.body.read)
  result = STORE.upsert(params[:topic], params[:page], body.fetch("content"))
  json result
end

delete "/wiki/:topic/:page" do
  deleted = STORE.delete(params[:topic], params[:page])
  halt 404, json(error: "Page not found") unless deleted
  status 204
end

get "/wiki/versions/:topic/:page" do
  json STORE.versions(params[:topic], params[:page])
end

# ─── LLM Query (SSE streaming) ────────────────────────────────────────────────

post "/wiki/ask" do
  body     = JSON.parse(request.body.read)
  question = body.fetch("question")

  content_type "text/event-stream"
  stream(:keep_open) do |out|
    WIKI_AGENT.ask(question) do |chunk|
      out << "data: #{chunk.to_json}\n\n"
    end
    out << "data: [DONE]\n\n"
    out.close
  end
end

# ─── Skill activation (SSE streaming) ─────────────────────────────────────────

get "/wiki/skills" do
  json SKILLS.list
end

post "/wiki/skills/:skill" do
  body  = JSON.parse(request.body.read)
  input = body.fetch("input")

  content_type "text/event-stream"
  stream(:keep_open) do |out|
    SKILLS.run(params[:skill], input) do |chunk|
      out << "data: #{chunk.to_json}\n\n"
    end
    out << "data: [DONE]\n\n"
    out.close
  end
end
