{ lib, python3Packages, fetchFromGitHub }:

python3Packages.buildPythonApplication rec {
  # Must match the project name in pyproject.toml (checked by nixpkgs).
  pname = "chronos";
  version = "0.1.0-unstable-2026-03-03";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "Input-BDF";
    repo = "ILSC-Chronos";
    rev = "1763d2d84e5f988f7ace8b6b4c6b5a5333b7d759";
    hash = "sha256-MEigGOFrvAot414WLsSXvBqP8smrRkbfmH90Ka27KgA=";
  };

  # Upstream ships neither a console script (only `python -m chronos`) nor a
  # package-data declaration for the logging preset the app reads at startup.
  postPatch = ''
    cat >> pyproject.toml <<'EOF'

    [project.scripts]
    chronos = "chronos.app:main"

    [tool.setuptools.package-data]
    chronos = ["_logging_settings.json"]
    EOF
  '';

  build-system = with python3Packages; [ setuptools ];

  dependencies = with python3Packages; [
    apscheduler
    beautifulsoup4
    caldav
    colorlog
    icalendar
    regex
    vobject
    x-wr-timezone
  ];

  pythonImportsCheck = [ "chronos" ];

  # Upstream ships no test suite.
  doCheck = false;

  meta = {
    description = "Service merging multiple CalDAV calendars into a single public one";
    homepage = "https://github.com/Input-BDF/ILSC-Chronos";
    license = lib.licenses.gpl3Only;
    mainProgram = "chronos";
    platforms = lib.platforms.linux;
  };
}
