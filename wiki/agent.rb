require "anthropic"

# Manages the pre-created WikiAgent and creates per-request sessions.
#
# The agent is created once (via setup.rb) and referenced by WIKI_AGENT_ID.
# Sessions are ephemeral: created per request, archived after the turn ends.
#
# Usage:
#   agent = WikiAgent.new(client:, agent_id:, env_id:, store_id:)
#
#   # Stream an answer to a question
#   agent.ask("What is prompt caching?") do |chunk|
#     print chunk  # text chunks as they stream
#   end
#
#   # Stream skill execution
#   agent.run_skill("Export tournament data as XLSX", skill: "xlsx") do |event|
#     handle(event)
#   end
class WikiAgent
  TERMINAL_STOP_REASONS = %w[end_turn retries_exhausted].freeze

  def initialize(client:, agent_id:, env_id:, store_id:)
    @client   = client
    @agent_id = agent_id
    @env_id   = env_id
    @store_id = store_id
  end

  # Yields text chunks as Claude streams an answer.
  # Returns the final agent message text.
  def ask(question, extra_pages: [], &block)
    run_session(question, extra_pages: extra_pages, &block)
  end

  # Fires a skill with the given input prompt, yielding stream events.
  # Returns paths of any output files written to /mnt/session/outputs/.
  def run_skill(prompt, skill: nil, extra_pages: [], &block)
    full_prompt = skill ? "Using the #{skill} skill: #{prompt}" : prompt
    run_session(full_prompt, extra_pages: extra_pages, &block)
  end

  private

  def run_session(message, extra_pages: [], &block)
    resources = [{
      type:             "memory_store",
      memory_store_id:  @store_id,
      access:           "read_write",
      instructions:     "Wiki knowledge base. Consult before answering; update when asked."
    }]

    session = @client.beta.sessions.create(
      agent:          @agent_id,
      environment_id: @env_id,
      title:          "wiki-session-#{Time.now.to_i}",
      resources:      resources
    )

    stream  = @client.beta.sessions.events.stream(session.id)
    @client.beta.sessions.events.send(
      session.id,
      events: [{ type: "user.message", content: [{ type: "text", text: message }] }]
    )

    seen_ids = Set.new
    output_text = +""

    stream.each do |event|
      next if seen_ids.include?(event.id)
      seen_ids.add(event.id)

      case event.type
      when "agent.message"
        text = Array(event.content).filter_map { |b| b.text if b.type == :text }.join
        output_text << text
        block&.call(text)
      when "session.status_terminated"
        break
      when "session.status_idle"
        break if TERMINAL_STOP_REASONS.include?(event.stop_reason&.type.to_s)
      end
    end

    archive_session(session.id)
    output_text
  end

  def archive_session(session_id)
    @client.beta.sessions.archive(session_id)
  rescue StandardError
    # best-effort cleanup
  end
end
