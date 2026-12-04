const String appName = 'OpenSD Viewer';
const String appSlug = 'open_sd_viewer';
const String updaterName = 'open_sd_viewer_updater';
const String pretendVarName = 'OPEN_SD_VIEWER_PRETEND_VERSION';
const String assetPrefix = appSlug;
const String appBinaryName = appSlug;
const String appAuthor = 'Diogo Sperandio';
const String appRepository = 'diogosperandio/camera_cam';
const String appHomepage = 'https://github.com/$appRepository';

/// Repositório consultado pelo atualizador. Vem do build (--dart-define), para
/// que builds locais sem o parâmetro não verifiquem atualizações.
const String githubRepo = String.fromEnvironment('GITHUB_REPO');
