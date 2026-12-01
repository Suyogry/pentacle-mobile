Pod::Spec.new do |s|
  s.name = 'PentacleLiveVoice'
  s.version = '1.0.0'
  s.summary = 'Optional native Pentacle voice companion and CarPlay surface'
  s.description = s.summary
  s.license = { :type => 'MIT' }
  s.author = 'Pentacle'
  s.homepage = 'https://github.com/HJK6/pentacle-mobile'
  s.platforms = { :ios => '15.1' }
  s.source = { :git => '' }
  s.static_framework = true
  s.dependency 'ExpoModulesCore'
  s.dependency 'PentacleVoiceCapture'
  # Community distribution of unmodified upstream WebRTC. Pin native input;
  # native/device qualification is required before installing a changed build.
  s.dependency 'WebRTC-lib', '= 158.0.0'
  s.source_files = '**/*.swift'
  s.frameworks = 'AVFoundation', 'CarPlay', 'Security'
  s.swift_version = '5.9'
end
