# frozen_string_literal: true

# Routes del plugin. Redmine mergea estas rutas con las del core en boot.
# La ruta que exponemos acá es sólo para el endpoint "reset a YAML" del panel
# de settings; la página de settings en sí la maneja Redmine core
# (/admin/plugins/redmine_cf_inheritance).

post 'cf_inheritance/settings/reset',
     to:  'cf_inheritance/settings#reset',
     as:  'cf_inheritance_settings_reset'
