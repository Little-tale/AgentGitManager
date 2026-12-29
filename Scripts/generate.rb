require 'xcodeproj'
include Xcodeproj::Project::Object
project = Xcodeproj::Project.new('AgentGitManager.xcodeproj')
app = project.new_target(:application, 'AgentGitManager', :osx, '14.0')
app.source_build_phase.add_file_reference(project.main_group.new_file('App/AgentGitManagerApp.swift'))
app.resources_build_phase.add_file_reference(project.main_group.new_file('App/Assets.xcassets'))
ref = project.new(XCLocalSwiftPackageReference)
ref.relative_path = '.'
project.root_object.package_references << ref
dep = project.new(XCSwiftPackageProductDependency)
dep.package = ref
dep.product_name = 'AGMDesktop'
app.package_product_dependencies << dep
file = project.new(PBXBuildFile)
file.product_ref = dep
app.frameworks_build_phase.files << file
(project.build_configurations + app.build_configurations).each do |c|
 c.build_settings['MACOSX_DEPLOYMENT_TARGET']='14.0'
 c.build_settings['SWIFT_VERSION']='6.0'
 c.build_settings['ONLY_ACTIVE_ARCH']='YES'
 c.build_settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS']='DEBUG' if c.name=='Debug'
end
signing = project.main_group.new_file("App/Signing.xcconfig")
app.build_configurations.each do |c|
 c.base_configuration_reference = signing
 c.build_settings['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
 c.build_settings.delete('ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME')
 c.build_settings.merge!('CODE_SIGN_ENTITLEMENTS'=>'App/AgentGitManager.entitlements','GENERATE_INFOPLIST_FILE'=>'YES','INFOPLIST_KEY_LSUIElement'=>'YES',
 'PRODUCT_BUNDLE_IDENTIFIER'=>'io.agentgitmanager.desktop'+(c.name=='Debug' ? '.debug' : ''),
 'ENABLE_HARDENED_RUNTIME'=>'YES','MARKETING_VERSION'=>'0.1.10','CURRENT_PROJECT_VERSION'=>'11',
 'INFOPLIST_KEY_NSLocalNetworkUsageDescription'=>'Connect to the SSH Git server selected during registration.')
end
require_relative 'debug_tools'
scheme=Xcodeproj::XCScheme.new
scheme.add_build_target(app)
add_debug_tools(project, scheme)
project.save
scheme.set_launch_target(app)
scheme.save_as(project.path,'AgentGitManager',true)
