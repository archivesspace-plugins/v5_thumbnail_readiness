# APPCONFIG_PLUGINS (JSON) loads the json gem before Bundler and breaks some releases
AppConfig[:plugins] = ['local', 'v5_thumbnail_readiness']
