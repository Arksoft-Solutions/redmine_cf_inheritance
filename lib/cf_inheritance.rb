# frozen_string_literal: true

# Módulo raíz del plugin redmine_cf_inheritance.
#
# Expone:
#   - Constantes globales del plugin (MAX_ANCESTOR_DEPTH, LOG_PREFIX, SUPPORTED_CLASSES).
#   - `CfInheritance.logger`: wrapper sobre Rails.logger que antepone LOG_PREFIX a cada mensaje.
module CfInheritance
  # Límite defensivo para la recursión Issue → Issue (padres/ancestros).
  MAX_ANCESTOR_DEPTH = 10

  # Prefijo fijo para todos los mensajes logueados por el plugin.
  LOG_PREFIX = '[cf_inheritance]'

  # Clases que el plugin sabe manejar en v1. El Chain valida contra esta lista.
  SUPPORTED_CLASSES = %w[TimeEntry Issue Project].freeze

  # Wrapper delgado sobre Rails.logger. Antepone LOG_PREFIX y absorbe el caso
  # "Rails no existe" (útil en tests unitarios standalone).
  class PrefixedLogger
    LEVELS = %i[debug info warn error fatal].freeze

    LEVELS.each do |lvl|
      define_method(lvl) do |msg|
        base = rails_logger
        return unless base

        base.public_send(lvl, "#{LOG_PREFIX} #{msg}")
      end
    end

    private

    def rails_logger
      return nil unless defined?(Rails) && Rails.respond_to?(:logger)

      Rails.logger
    end
  end

  class << self
    def logger
      @logger ||= PrefixedLogger.new
    end

    # Útil en tests para inyectar un logger alternativo.
    attr_writer :logger
  end
end
