Pod::Spec.new do |s|
  s.name             = 'whysignage_pqc_ffi'
  s.version          = '0.1.0'
  s.summary          = 'Hybrid Post-Quantum FFI library (Ed25519 + FIPS 204 ML-DSA-65) for macOS.'
  s.homepage         = 'https://whysignage.com'
  s.license          = { :type => 'AGPL-3.0-or-later' }
  s.author           = { 'WhySignage' => 'maintainers@whysignage.com' }
  s.source           = { :path => '.' }
  s.platform         = :osx, '12.0'
  s.static_framework = true
  s.source_files     = 'Classes/**/*.c'
  s.vendored_libraries = 'libwhysignage_pqc_ffi.a'
  s.user_target_xcconfig = {
    'OTHER_LDFLAGS' => '$(inherited) -Wl,-u,_ws_pqc_ffi_force_keep'
  }
end
