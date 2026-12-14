module Fastlane
  module Actions
    class ExtractXcresultImagesAction < Action
      def self.run(params)
        require 'json'
        xcresult_path = params[:xcresult_path]
        output_dir = params[:output_dir]
        test_id = params[:test_id]
        use_manifest_names = params[:use_manifest_names]
        FileUtils.mkdir_p(output_dir)

        # Export all attachments
        command = [
          "xcrun", 
          "xcresulttool", 
          "export attachments",
          "--path '#{xcresult_path}'",
          "--test-id \"#{test_id}\"",
          "--output-path #{output_dir}"
        ].join(" ")
        Actions.sh(command)

        if use_manifest_names
          rename_manifest_attachments(output_dir)
          FileUtils.rm_f("#{output_dir}/manifest.json")
          return
        end

        command = [
          "xcrun",
          "xcresulttool",
          "get", 
          "test-results", 
          "activities", 
          "--path #{xcresult_path}",
          "--test-id \"#{test_id}\""
        ].join(" ")
      
        # Fetch the root XCResult JSON
        json = Actions.sh(command)
        data = JSON.parse(json)

        uuid_map = {}

        data["testRuns"]&.each do |run|
          collect_attachments(run["activities"], uuid_map)
        end

        uuid_map.each do |uuid, name|
          Dir.glob("#{output_dir}/#{uuid}.*").each do |file|
            extension = File.extname(file)

            # Only keep the part of name before __END if it exists
            name = name.split("__END").first if name.include?("__END")

            destination = "#{output_dir}/#{name}#{extension}"
            FileUtils.mkdir_p(File.dirname(destination))
            UI.user_error!("Duplicate XCResult attachment name: #{name}#{extension}") if File.exist?(destination)
            File.rename(file, destination)
          end
        end

        FileUtils.rm_rf("#{output_dir}/manifest.json")
      end

      def self.rename_manifest_attachments(output_dir)
        manifest = JSON.parse(File.read("#{output_dir}/manifest.json"))
        attachments = manifest.flat_map do |test|
          (test["attachments"] || []).map do |attachment|
            {
              exported_name: attachment["exportedFileName"],
              name: stable_manifest_name(attachment["suggestedHumanReadableName"]),
              test_identifier: test["testIdentifier"]
            }
          end
        end

        duplicate_names = attachments.map { |attachment| attachment[:name] }
                                     .tally
                                     .select { |_, count| count > 1 }
                                     .keys

        attachments.each do |attachment|
          source = File.join(output_dir, attachment[:exported_name])
          extension = File.extname(source)
          name = attachment[:name]
          if duplicate_names.include?(name)
            test_name = attachment[:test_identifier]
                                      .split("/", 2)
                                      .last
                                      .delete_suffix("()")
                                      .sub(/-\d+\z/, "")
            name = "#{name}--#{test_name.gsub(/[^A-Za-z0-9._ -]/, '-')}"
          end

          destination = File.join(output_dir, "#{name}#{extension}")
          FileUtils.mkdir_p(File.dirname(destination))
          UI.user_error!("Duplicate XCResult attachment name: #{File.basename(destination)}") if File.exist?(destination)
          File.rename(source, destination)
        end
      end

      def self.stable_manifest_name(suggested_name)
        uuid = /[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/
        suggested_name.sub(/_\d+_#{uuid}/, "").sub(/\.png\z/i, "")
      end

      # Recursive method to collect all attachments from nested activities
      def self.collect_attachments(activities, uuid_map)
        activities&.each do |activity|
          if activity["attachments"]
            activity["attachments"].each do |attachment|
              uuid = attachment["uuid"]
              name = attachment["name"]
              uuid_map[uuid] = name if uuid && name
            end
          end

          # Recurse into childActivities
          if activity["childActivities"]
            collect_attachments(activity["childActivities"], uuid_map)
          end
        end
      end

      def self.description
        "Extracts images from an XCResult bundle and renames them based on their attachment names"
      end

      def self.available_options
        [
          FastlaneCore::ConfigItem.new(key: :xcresult_path,
                                      description: "Path to the XCResult bundle",
                                      type: String,
                                      optional: false),
          FastlaneCore::ConfigItem.new(key: :output_dir,
                                      description: "Directory where the images will be extracted",
                                      type: String,
                                      optional: false),
          FastlaneCore::ConfigItem.new(key: :test_id,
                                      description: "Test case or suite identifier whose attachments should be extracted",
                                      type: String,
                                      default_value: "TakeScreenshotTests/testPaywallValidationScreenshots()",
                                      optional: false),
          FastlaneCore::ConfigItem.new(key: :use_manifest_names,
                                      description: "Use stable names derived from the export manifest instead of test activities",
                                      type: Boolean,
                                      default_value: false,
                                      optional: false)
        ]
      end

      def self.authors
        ["RevenueCat"]
      end

      def self.is_supported?(platform)
        [:ios, :mac].include?(platform)
      end
    end
  end
end
