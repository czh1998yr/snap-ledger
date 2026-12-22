#!/usr/bin/env ruby
# frozen_string_literal: true

# 在 CI 构建阶段按需将原生 iOS 小组件扩展（HaiLedgerWidgets）与 Apple Watch 配套应用（HaiLedgerWatch）
# 注入到 ios/Runner.xcodeproj 中并配置手动签名与嵌入阶段，避免在未配置扩展描述文件时破坏主包构建。

require 'xcodeproj'

project_path = ENV.fetch('PROJECT_PATH', 'ios/Runner.xcodeproj')
main_bundle_id = ENV.fetch('MAIN_BUNDLE_ID')
team_id = ENV.fetch('TEAM_ID')
sign_identity = ENV.fetch('SIGN_IDENTITY')
marketing_version = ENV.fetch('MARKETING_VERSION', '1.0.0')
build_number = ENV.fetch('BUILD_NUMBER', '1')

widget_bundle_id = ENV.fetch('WIDGET_BUNDLE_ID', '').strip
widget_profile_name = ENV.fetch('WIDGET_PROFILE_NAME', '').strip
watch_bundle_id = ENV.fetch('WATCH_BUNDLE_ID', '').strip
watch_profile_name = ENV.fetch('WATCH_PROFILE_NAME', '').strip

enable_widget = !widget_bundle_id.empty? && !widget_profile_name.empty?
enable_watch = !watch_bundle_id.empty? && !watch_profile_name.empty?

unless enable_widget || enable_watch
  puts '[configure_ios_extensions] 未启用扩展或手表目标，跳过 Xcode 工程注入。'
  exit 0
end

project = Xcodeproj::Project.open(project_path)
runner = project.targets.find { |t| t.name == 'Runner' }
raise 'Runner target not found in project.pbxproj' unless runner

def ensure_profile_config(project, target)
  return if target.build_configurations.any? { |c| c.name == 'Profile' }

  release_cfg = target.build_configurations.find { |c| c.name == 'Release' }
  profile_cfg = project.new(Xcodeproj::Project::Object::XCBuildConfiguration)
  profile_cfg.name = 'Profile'
  profile_cfg.build_settings = release_cfg ? release_cfg.build_settings.dup : {}
  target.build_configuration_list.build_configurations << profile_cfg
end

def find_or_create_group(parent, name, path)
  existing = parent.children.find { |c| c.isa == 'PBXGroup' && (c.name == name || c.path == path) }
  return existing if existing

  group = parent.new_group(name, path)
  group.source_tree = '<group>'
  group
end

def find_or_create_file(group, relative_path)
  existing = group.files.find { |f| f.path == relative_path || File.basename(f.path.to_s) == File.basename(relative_path) }
  return existing if existing

  group.new_file(relative_path)
end

# 避免 Xcode 15/16 下 Flutter `Thin Binary` 与 Embed Extensions/Watch 产生 Cycle inside Runner 报错
def move_phase_before_thin_binary(runner, phase)
  thin_idx = runner.build_phases.index { |p| p.respond_to?(:name) && p.name == 'Thin Binary' }
  return unless thin_idx

  runner.build_phases.delete(phase)
  thin_idx = runner.build_phases.index { |p| p.respond_to?(:name) && p.name == 'Thin Binary' }
  runner.build_phases.insert(thin_idx, phase)
end

shared_group = find_or_create_group(project.main_group, 'Shared', 'Shared')
shared_snapshot_file = find_or_create_file(shared_group, 'WidgetSnapshotStore.swift')

# 1. 注入 iOS 桌面与锁屏小组件扩展 (HaiLedgerWidgets.appex)
if enable_widget
  puts "[configure_ios_extensions] 正在注入 HaiLedgerWidgets (#{widget_bundle_id}, profile=#{widget_profile_name})"

  widget_target = project.targets.find { |t| t.name == 'HaiLedgerWidgets' }
  widget_target ||= project.new_target(:app_extension, 'HaiLedgerWidgets', :ios, '18.0')
  ensure_profile_config(project, widget_target)

  widget_group = find_or_create_group(project.main_group, 'HaiLedgerWidgets', 'HaiLedgerWidgets')
  widget_swift = find_or_create_file(widget_group, 'HaiLedgerWidgets.swift')
  find_or_create_file(widget_group, 'Info.plist')
  find_or_create_file(widget_group, 'HaiLedgerWidgets.entitlements')

  widget_sources = [widget_swift, shared_snapshot_file]
  widget_sources.each do |file_ref|
    unless widget_target.source_build_phase.files_references.include?(file_ref)
      widget_target.source_build_phase.add_file_reference(file_ref)
    end
  end

  widget_target.build_configurations.each do |config|
    s = config.build_settings
    s['SDKROOT'] = 'iphoneos'
    s['SUPPORTED_PLATFORMS'] = 'iphoneos iphonesimulator'
    s['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
    s['TARGETED_DEVICE_FAMILY'] = '1,2'
    s['SWIFT_VERSION'] = '5.0'
    s['INFOPLIST_FILE'] = 'HaiLedgerWidgets/Info.plist'
    s['GENERATE_INFOPLIST_FILE'] = 'NO'
    s['CODE_SIGN_ENTITLEMENTS'] = 'HaiLedgerWidgets/HaiLedgerWidgets.entitlements'
    s['PRODUCT_NAME'] = '$(TARGET_NAME)'
    s['PRODUCT_BUNDLE_IDENTIFIER'] = widget_bundle_id
    s['MARKETING_VERSION'] = marketing_version
    s['CURRENT_PROJECT_VERSION'] = build_number
    s['SKIP_INSTALL'] = 'YES'
    s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
    s['CODE_SIGN_STYLE'] = 'Manual'
    s['CODE_SIGN_IDENTITY'] = sign_identity
    s['CODE_SIGN_IDENTITY[sdk=iphoneos*]'] = sign_identity
    s['DEVELOPMENT_TEAM'] = team_id
    s['PROVISIONING_PROFILE_SPECIFIER'] = widget_profile_name
    s['CLANG_ENABLE_MODULES'] = 'YES'
    s['ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES'] = 'NO'
    s['LD_RUNPATH_SEARCH_PATHS'] = [
      '$(inherited)',
      '@executable_path/Frameworks',
      '@executable_path/../../Frameworks'
    ]
    if config.name == 'Debug'
      s['SWIFT_OPTIMIZATION_LEVEL'] = '-Onone'
    else
      s['SWIFT_COMPILATION_MODE'] = 'wholemodule'
      s['SWIFT_OPTIMIZATION_LEVEL'] = '-O'
    end
  end

  runner.add_dependency(widget_target) unless runner.dependencies.any? { |d| d.target == widget_target }

  embed_ext_phase = runner.copy_files_build_phases.find { |p| p.name == 'Embed Foundation Extensions' }
  unless embed_ext_phase
    embed_ext_phase = runner.new_copy_files_build_phase('Embed Foundation Extensions')
    embed_ext_phase.dst_subfolder_spec = '13' # PlugIns
    embed_ext_phase.dst_path = ''
  end
  unless embed_ext_phase.files_references.include?(widget_target.product_reference)
    bf = embed_ext_phase.add_file_reference(widget_target.product_reference, true)
    bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
  end
  move_phase_before_thin_binary(runner, embed_ext_phase)
end

# 2. 注入 Apple Watch (watchOS 10+ 单目标 SwiftUI) 配套应用 (HaiLedgerWatch.app)
if enable_watch
  puts "[configure_ios_extensions] 正在注入 HaiLedgerWatch (#{watch_bundle_id}, companion=#{main_bundle_id}, profile=#{watch_profile_name})"

  watch_target = project.targets.find { |t| t.name == 'HaiLedgerWatch' }
  watch_target ||= project.new_target(:application, 'HaiLedgerWatch', :watchos, '10.0')
  ensure_profile_config(project, watch_target)

  watch_group = find_or_create_group(project.main_group, 'HaiLedgerWatch', 'HaiLedgerWatch')
  watch_app_swift = find_or_create_file(watch_group, 'HaiLedgerWatchApp.swift')
  watch_store_swift = find_or_create_file(watch_group, 'WatchStore.swift')
  watch_assets = find_or_create_file(watch_group, 'Assets.xcassets')
  find_or_create_file(watch_group, 'Info.plist')

  [watch_app_swift, watch_store_swift, shared_snapshot_file].each do |file_ref|
    unless watch_target.source_build_phase.files_references.include?(file_ref)
      watch_target.source_build_phase.add_file_reference(file_ref)
    end
  end

  unless watch_target.resources_build_phase.files_references.include?(watch_assets)
    watch_target.resources_build_phase.add_file_reference(watch_assets)
  end

  watch_target.build_configurations.each do |config|
    s = config.build_settings
    s['SDKROOT'] = 'watchos'
    s['SUPPORTED_PLATFORMS'] = 'watchos watchsimulator'
    s['WATCHOS_DEPLOYMENT_TARGET'] = '10.0'
    s['TARGETED_DEVICE_FAMILY'] = '4'
    s['SWIFT_VERSION'] = '5.0'
    s['INFOPLIST_FILE'] = 'HaiLedgerWatch/Info.plist'
    s['GENERATE_INFOPLIST_FILE'] = 'NO'
    s['PRODUCT_NAME'] = '$(TARGET_NAME)'
    s['PRODUCT_BUNDLE_IDENTIFIER'] = watch_bundle_id
    s['WK_COMPANION_APP_BUNDLE_IDENTIFIER'] = main_bundle_id
    s['MARKETING_VERSION'] = marketing_version
    s['CURRENT_PROJECT_VERSION'] = build_number
    s['SKIP_INSTALL'] = 'YES'
    s['ASSETCATALOG_COMPILER_APPICON_NAME'] = 'AppIcon'
    s['CODE_SIGN_STYLE'] = 'Manual'
    s['CODE_SIGN_IDENTITY'] = sign_identity
    s['CODE_SIGN_IDENTITY[sdk=watchos*]'] = sign_identity
    s['DEVELOPMENT_TEAM'] = team_id
    s['PROVISIONING_PROFILE_SPECIFIER'] = watch_profile_name
    s['CLANG_ENABLE_MODULES'] = 'YES'
    s['ENABLE_PREVIEWS'] = 'YES'
    s['LD_RUNPATH_SEARCH_PATHS'] = [
      '$(inherited)',
      '@executable_path/Frameworks'
    ]
    if config.name == 'Debug'
      s['SWIFT_OPTIMIZATION_LEVEL'] = '-Onone'
    else
      s['SWIFT_COMPILATION_MODE'] = 'wholemodule'
      s['SWIFT_OPTIMIZATION_LEVEL'] = '-O'
    end
  end

  runner.add_dependency(watch_target) unless runner.dependencies.any? { |d| d.target == watch_target }

  embed_watch_phase = runner.copy_files_build_phases.find { |p| p.name == 'Embed Watch Content' }
  unless embed_watch_phase
    embed_watch_phase = runner.new_copy_files_build_phase('Embed Watch Content')
    embed_watch_phase.dst_subfolder_spec = '16' # Products Directory
    embed_watch_phase.dst_path = '$(CONTENTS_FOLDER_PATH)/Watch'
  end
  unless embed_watch_phase.files_references.include?(watch_target.product_reference)
    bf = embed_watch_phase.add_file_reference(watch_target.product_reference, true)
    bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
  end
  move_phase_before_thin_binary(runner, embed_watch_phase)
end

project.save
puts '[configure_ios_extensions] Xcode 工程注入完成。'
