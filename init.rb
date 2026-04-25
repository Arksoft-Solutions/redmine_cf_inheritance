# frozen_string_literal: true

# Punto de entrada del plugin redmine_cf_inheritance.
#
# Zeitwerk (Rails 7.1 / Redmine 6) autoloadea app/ del plugin pero NO lib/,
# así que requerimos manualmente los archivos de lib/ desde acá. Los patches
# se aplican dentro de Rails.application.config.after_initialize.

require_relative 'lib/cf_inheritance'
require_relative 'lib/cf_inheritance/chain'
require_relative 'lib/cf_inheritance/resolver'
require_relative 'lib/cf_inheritance/config'
require_relative 'lib/cf_inheritance/source_walker'
require_relative 'lib/cf_inheritance/inheritor'
require_relative 'lib/cf_inheritance/patches/time_entry_patch'
require_relative 'lib/cf_inheritance/patches/issue_patch'

Redmine::Plugin.register :redmine_cf_inheritance do
  name        'Custom Field Inheritance'
  author      'Arksoft Solutions - Jorge Rodriguez'
  description 'Hereda valores de custom fields entre clases (TimeEntry/Issue/Project) ' \
              'siguiendo cadenas configurables. Sucesor de redmine_perfil_autocomplete.'
  version     '1.0.0'
  url         'https://arksoft.ar'
  author_url  'https://arksoft.ar'

  requires_redmine version_or_higher: '6.0.0'

  settings default: { 'chains' => [] },
           partial: 'settings/redmine_cf_inheritance_settings'
end

# Usamos after_initialize en vez de to_prepare:
#
# En Redmine 6 / Rails 7.2 con Zeitwerk, cuando init.rb del plugin se evalúa
# la fase to_prepare ya pasó. En development to_prepare se vuelve a disparar
# en cada reload de clases, así que el prepend igual termina aplicándose; pero
# en production no hay reload, y el bloque registrado nunca corre → el patch
# nunca se aplica y el before_save no se engancha.
#
# after_initialize corre una única vez al final del boot (en dev y en prod),
# con todas las clases del core ya cargadas, que es exactamente la ventana
# que necesitamos para hacer el prepend. Los guards `unless include?` mantienen
# la idempotencia por las dudas.
Rails.application.config.after_initialize do
  unless TimeEntry.include?(CfInheritance::Patches::TimeEntryPatch)
    TimeEntry.prepend(CfInheritance::Patches::TimeEntryPatch)
  end

  unless Issue.include?(CfInheritance::Patches::IssuePatch)
    Issue.prepend(CfInheritance::Patches::IssuePatch)
  end

  CfInheritance::Config.reset_cache!
  CfInheritance::Resolver.clear_cache!
end
