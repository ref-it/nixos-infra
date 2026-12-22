{
  lib,
  buildPythonPackage,
  fetchFromGitHub,
  callPackage,
  pretix-plugin-build,
  setuptools,
  django,
  oic,
}:

buildPythonPackage rec {
  pname = "pretix-oidc";
  version = "2.3.1";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "thegcat";
    repo = "pretix-oidc";
    rev = "v${version}";
    hash = "sha256-qG2N9KGizAe8C1hQV1kgLAPhg64PgVNtiazeeOlPzCI=";
  };

  build-system = [
    django
    pretix-plugin-build
    setuptools
  ];

  postBuild = ''
    make
  '';

  dependencies = [
    (callPackage ./dictlib.nix { })
    oic
  ];

  doCheck = false;

  pythonImportsCheck = [ "pretix_oidc" ];

  meta = {
    description = "OIDC authentication plugin for pretix";
    homepage = "https://github.com/thegcat/pretix-oidc";
    license = lib.licenses.asl20;
  };
}
