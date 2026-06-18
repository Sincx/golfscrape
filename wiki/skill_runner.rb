require "yaml"
require_relative "agent"

# Discovers and activates skills registered in wiki/skills/*.yml.
#
# Skill manifest format (wiki/skills/my_skill.yml):
#
#   name:        export_xlsx
#   display:     "Export to Excel"
#   description: "Exports wiki content or query results as a formatted .xlsx file."
#   input_schema:
#     type: object
#     properties:
#       topic:   { type: string, description: "Wiki topic to export" }
#       query:   { type: string, description: "Filter rows to matching query" }
#     required: [topic]
#   system_addendum: |
#     Generate a table with columns: Page, Summary, Tags.
#     Write the output file to /mnt/session/outputs/export.xlsx.
class SkillRunner
  SKILLS_DIR = File.join(__dir__, "skills")

  def initialize(agent:, client:)
    @agent  = agent
    @client = client
  end

  # Returns array of { name:, display:, description: } hashes.
  def list
    manifests.map { |m| m.slice("name", "display", "description") }
  end

  # Activates a skill by name, yielding text chunks via SSE.
  # Returns the full output text and a list of output file paths.
  def run(skill_name, input, &block)
    manifest = manifests.find { |m| m["name"] == skill_name }
    raise ArgumentError, "Unknown skill: #{skill_name}" unless manifest

    prompt = build_prompt(manifest, input)
    @agent.run_skill(prompt, skill: skill_name, &block)
  end

  private

  def manifests
    @manifests ||= Dir[File.join(SKILLS_DIR, "*.yml")].map do |path|
      YAML.safe_load_file(path)
    end
  end

  def build_prompt(manifest, input)
    parts = []
    parts << "Skill: #{manifest['display'] || manifest['name']}"
    parts << manifest["system_addendum"] if manifest["system_addendum"]
    parts << "Input: #{input.is_a?(Hash) ? input.to_json : input}"
    parts.join("\n\n")
  end
end
