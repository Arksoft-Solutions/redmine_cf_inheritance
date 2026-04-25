# frozen_string_literal: true

require_relative '../cf_inheritance'

module CfInheritance
  # Value object inmutable: representa UNA cadena de herencia entre clases.
  #
  # Ejemplo: Chain.build(field_name: 'Perfil', chain: %w[TimeEntry Issue Project])
  # significa "al guardar un TimeEntry, si el CF 'Perfil' está vacío, buscalo
  # primero en el Issue asociado y después en el Project asociado".
  #
  # Diseñado como Data.define (Ruby 3.2+): inmutable, igualdad por valor.
  class Chain < Data.define(
    :field_name,
    :chain,
    :overwrite,
    :only_on_create,
    :field_id,
    :disabled,
    :source
  )
    # Clases aceptadas como target (la clase que "recibe" el valor heredado).
    # Project queda fuera a propósito: un Project no hereda de nada.
    VALID_TARGETS = %w[TimeEntry Issue].freeze

    # Tabla de fuentes permitidas por cada target. Si el target es TimeEntry,
    # sólo tiene sentido heredar desde Issue o Project. Si el target es Issue,
    # Issue aparece como fuente válida (significa "ancestros via parent").
    ALLOWED_SOURCES = {
      'TimeEntry' => %w[Issue Project].freeze,
      'Issue'     => %w[Issue Project].freeze
    }.freeze

    # Factory con defaults aplicados. Preferir esta sobre `.new` directo porque
    # Data.define no soporta defaults por campo en su initializer.
    def self.build(attrs)
      attrs = attrs.transform_keys(&:to_sym)
      new(
        field_name:     attrs[:field_name],
        chain:          Array(attrs[:chain]).map(&:to_s).freeze,
        overwrite:      !!attrs[:overwrite],
        only_on_create: !!attrs[:only_on_create],
        field_id:       attrs[:field_id],
        disabled:       !!attrs[:disabled],
        source:         (attrs[:source] || :yaml).to_sym
      )
    end

    # Primera clase de la chain: el "destino" que recibe el valor heredado.
    def target_class
      chain.first
    end

    # Clases restantes, en orden de prioridad (primer match gana).
    def source_classes
      chain[1..] || []
    end

    # Chequea si esta chain aplica a un objeto dado (compara class name).
    def applies_to?(obj)
      return false if obj.nil?

      obj.class.name == target_class
    end

    def valid?
      validation_errors.empty?
    end

    # Devuelve array de mensajes de error (vacío si la chain es válida).
    # Orden de chequeos: estructura básica → clases soportadas → target válido → fuentes válidas.
    def validation_errors
      errors = []
      errors.concat(structural_errors)
      return errors unless errors.empty?

      errors.concat(class_errors)
      return errors unless errors.empty?

      errors.concat(target_errors)
      return errors unless errors.empty?

      errors.concat(source_errors)
      errors
    end

    private

    def structural_errors
      errs = []
      errs << 'field_name requerido' if field_name.nil? || field_name.to_s.strip.empty?
      errs << 'chain no puede estar vacía' if chain.nil? || chain.empty?
      errs
    end

    def class_errors
      unknown = chain - SUPPORTED_CLASSES
      return [] if unknown.empty?

      ["clases no soportadas: #{unknown.join(', ')}"]
    end

    def target_errors
      return [] if VALID_TARGETS.include?(target_class)

      ["target inválido: #{target_class} (Project no puede ser target)"]
    end

    def source_errors
      allowed = ALLOWED_SOURCES[target_class] || []
      invalid = source_classes - allowed
      return [] if invalid.empty?

      ["fuentes inválidas para target #{target_class}: #{invalid.join(', ')}"]
    end
  end
end
