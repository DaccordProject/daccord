# frozen_string_literal: true

require "yaml"

# Check parsed YAML so inline steps and reusable workflow calls are covered.
publishers = {
  "release" => %w[release website-rebuild],
  "release-recovery" => %w[publish],
  "web-deploy" => %w[deploy]
}

Dir.glob(".github/workflows/*.{yaml,yml}").each do |path|
  workflow = YAML.safe_load_file(path, aliases: true)
  name = File.basename(path, ".*")
  workflow.fetch("jobs").each do |id, job|
    context = "#{path} job #{id}"
    permissions = job.fetch("permissions", workflow.fetch("permissions", {}))
    writable = permissions == "write-all" ||
      (permissions.is_a?(Hash) && permissions["contents"] == "write")
    expected = publishers.fetch(name, []).include?(id)
    abort "#{context} has unexpected contents permissions" unless writable == expected

    abort "#{context} inherits all secrets" if job["secrets"] == "inherit"
    [job, *job.fetch("steps", [])].each do |step|
      action = step["uses"]
      next if !action || action.start_with?("./")

      abort "#{context} must pin #{action}" unless action.match?(/@[a-f0-9]{40}\z/)
      if action.start_with?("actions/checkout@") && step.dig("with", "persist-credentials") != false
        abort "#{context} must disable checkout credential persistence"
      end
    end
  end
end
