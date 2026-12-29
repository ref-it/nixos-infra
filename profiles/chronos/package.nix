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
  #
  # Recurring source events are expanded into one occurrence per date, all
  # sharing the series' UID and told apart only by RECURRENCE-ID. Upstream keys
  # events by UID alone, so the occurrences overwrite each other and only one
  # per series reaches the target. The RECURRENCE-ID is appended to the key;
  # events without one keep their old key, so existing targets stay matched.
  postPatch = ''
    substituteInPlace src/chronos/chronos_event.py \
      --replace-fail \
        '        return f"{self.uid}".encode("utf-8")' \
        '        rid = self.ical.get("recurrence-id")
            if rid is not None:
                return f"{self.uid}_{rid.to_ical().decode()}".encode("utf-8")
            return f"{self.uid}".encode("utf-8")'

    # Descriptions are cleaned up in their escaped iCal form (`\n`, `\,`) and
    # handed back as such, so icalendar escapes them a second time on writing
    # and the target shows literal backslashes. Unescape them before that.
    substituteInPlace src/chronos/chronos_event.py \
      --replace-fail \
        '        result = icalendar.vText(nocmt)' \
        '        nocmt = regex.sub(r"\\([\\,;nN])", lambda m: "\n" if m.group(1) in "nN" else m.group(1), nocmt)
            result = icalendar.vText(nocmt)'

    # Only remove real HTML tags, not names like `<bc>`. The second pass would
    # strip them again, BeautifulSoup has already removed all tags by then.
    substituteInPlace src/chronos/helpers.py \
      --replace-fail \
        '    text = text_input.replace("<br>", "\\n")' \
        '    tags = "a|b|blockquote|br|code|div|em|font|h[1-6]|hr|i|img|li|ol|p|pre|s|script|small|span|strong|style|sub|sup|table|tbody|td|th|thead|tr|u|ul"
        text = regex.sub(rf"<(?!/?(?:{tags})(?:[\s/>]|\\n)|!--)", "&lt;", text_input, flags=regex.IGNORECASE)
        text = text.replace("<br>", "\\n")' \
      --replace-fail \
        '    # strip other tags
        f = HTMLFilter()
        f.feed(text_without_links)

        result = f.text
        return result' \
        '    return text_without_links'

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
