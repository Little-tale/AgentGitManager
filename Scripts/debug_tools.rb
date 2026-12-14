require 'xcodeproj'

# Add the development clients to Run, not to the shipping app or its archive.
def add_debug_tools(project, scheme)
  ref = project.root_object.package_references.first
  {'agm-debug'=>'AGMCLI', 'agm-mcp-debug'=>'AGMMCP'}.each do |name, source|
    target = project.new_target(:command_line_tool, name, :osx, '14.0')
    target.build_configurations.each do |config|
      config.build_settings.merge!('SWIFT_VERSION'=>'6.0', 'CODE_SIGN_IDENTITY'=>'-', 'SKIP_INSTALL'=>'YES')
    end
    Dir["Sources/#{source}/*.swift"].sort.each do |path|
      target.source_build_phase.add_file_reference(project.main_group.new_file(path))
    end
    dep = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
    dep.package = ref
    dep.product_name = 'AGMClient'
    target.package_product_dependencies << dep
    file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
    file.product_ref = dep
    target.frameworks_build_phase.files << file
    scheme.add_build_target(target)
    entry = scheme.build_action.entries.last
    entry.build_for_archiving = false
    entry.build_for_profiling = false
  end
end
