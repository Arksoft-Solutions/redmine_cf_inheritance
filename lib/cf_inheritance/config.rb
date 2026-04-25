# frozen_string_literal: true

require 'yaml'
require_relative '../cf_inheritance'
require_relative 'chain'

module CfInheritance
  # Fuente de verdad mergeada: YAML base + override desde la UI de Settings.
  #
  #   CfInheritance::Config.load   # => [Chain, Chain, ...] (sólo válidas y habilitadas)
  #   CfInheritance::Config.reset_cache!
  #
  # Precedencia por la tupla `(field_name, target_class)`: si la UI define una
  # chain para ese par, pisa a la del YAML. Dos chains con el mismo `field_name`
  # pero distinto target coexisten (p.ej. "Perfil" con target TimeEntry y
  # "Perfil" con target Issue). El flag `disabled: true` neutraliza cualquier
  # chain. Chains inválidas se filtran; se loguea WARN al build.
  module Config
    DEFAULT_YAML_PATH = File.expand_path('../../config/cf_inheritance.yml', __dir__)

    @cache = nil
    @mutex = Mutex.new
    @yaml_path = DEFAULT_YAML_PATH
    @ui_source_override = nil

    class << self
      def load
        @mutex.synchronize do
          @cache ||= build_chains
        end
      end

      def reset_cache!
        @mutex.synchronize { @cache = nil }
      end

      # Test seams: no tocar en producción.
      attr_accessor :yaml_path, :ui_source_override

      def reset_for_tests!
        @mutex.synchronize do
          @cache = nil
          @yaml_path = DEFAULT_YAML_PATH
          @ui_source_override = nil
        end
      end

      private

      def build_chains
        yaml_chains = load_yaml
        ui_chains   = load_ui

        # Validamos ANTES del merge: merge() dedupe-a por (field_name, target_class)
        # y descarta las chains con cualquiera de los dos en nil/vacío sin
        # loguearlas. Si dejáramos el partition después del merge, los inválidos
        # estructurales (p.ej. un item YAML que no era un Hash) se perdían en
        # silencio. Además esto evita que una UI inválida para una tupla
        # (X, TimeEntry) pise una YAML válida para esa misma tupla.
        yaml_valid, yaml_invalid = yaml_chains.partition(&:valid?)
        ui_valid,   ui_invalid   = ui_chains.partition(&:valid?)
        warn_invalid(yaml_invalid + ui_invalid)

        merge(yaml_valid, ui_valid).reject(&:disabled)
      end

      def load_yaml
        path = @yaml_path
        return [] unless File.exist?(path)

        data = YAML.safe_load_file(path, permitted_classes: [Symbol], aliases: true)
        parse_chains(data, :yaml)
      rescue StandardError => e
        CfInheritance.logger.error(
          "fallo al leer YAML #{path}: #{e.class} #{e.message}"
        )
        []
      end

      # UI puede venir en dos formatos:
      #   - estructurado: { 'chains' => [ {field_name:..., chain:[...], ...}, ... ] }
      #   - raw YAML:     { 'chains_yaml' => "chains:\n  - field_name: ...\n    chain: [TimeEntry, Issue]\n" }
      # El segundo es el que usa la UI de Settings (textarea). El primero lo
      # usan tests y hipotéticos integradores que escriban el Setting a mano.
      def load_ui
        data = @ui_source_override
        data ||= defined?(Setting) ? Setting.plugin_redmine_cf_inheritance : nil
        return [] unless data.is_a?(Hash)

        yaml_text = data['chains_yaml'] || data[:chains_yaml]
        if yaml_text.is_a?(String) && !yaml_text.strip.empty?
          parsed = YAML.safe_load(yaml_text, permitted_classes: [Symbol], aliases: true)
          parse_chains(parsed, :ui)
        else
          parse_chains(data, :ui)
        end
      rescue StandardError => e
        CfInheritance.logger.error(
          "fallo al leer chains desde UI settings: #{e.class} #{e.message}"
        )
        []
      end

      def parse_chains(data, source)
        return [] unless data.is_a?(Hash)

        raw = data['chains'] || data[:chains] || []
        Array(raw).map do |h|
          # Items no-Hash (YAML con valores sueltos, strings, etc.) los
          # convertimos en hash vacío — Chain.build produce una chain
          # estructuralmente inválida que build_chains loguea como WARN.
          attrs = h.is_a?(Hash) ? h.to_h : {}
          Chain.build(attrs.merge(source: source))
        end
      end

      # Index por (field_name, target_class); UI pisa YAML porque se itera
      # segundo. Permite múltiples chains con el mismo field_name si los
      # targets son distintos (caso real: "Perfil" con target TimeEntry y
      # "Perfil" con target Issue conviven para resolver herencia tanto al
      # guardar TEs como al guardar subtareas).
      def merge(yaml_chains, ui_chains)
        by_key = {}
        [yaml_chains, ui_chains].each do |list|
          list.each do |c|
            next unless c.field_name && c.target_class

            by_key[[c.field_name, c.target_class]] = c
          end
        end
        by_key.values
      end

      def warn_invalid(chains)
        chains.each do |c|
          CfInheritance.logger.warn(
            "chain inválida field_name=#{c.field_name.inspect}: #{c.validation_errors.join('; ')}"
          )
        end
      end
    end
  end
end
