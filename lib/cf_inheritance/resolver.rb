# frozen_string_literal: true

require_relative '../cf_inheritance'

module CfInheritance
  # Resolver: traduce (field_name, custom_field_class) → objeto CustomField concreto.
  #
  # Cachea resultados en memoria (incluyendo nil) para evitar queries repetidas
  # sobre cada save. El cache se indexa por [name, class_name], así
  # IssueCustomField("Perfil") y TimeEntryCustomField("Perfil") son entradas distintas.
  #
  # Thread-safe vía Mutex para no duplicar queries en Puma con múltiples workers
  # de threads atacando el mismo hash.
  module Resolver
    @cache = {}
    @mutex = Mutex.new

    class << self
      def lookup(field_name, custom_field_class)
        return nil if blank?(field_name) || custom_field_class.nil?

        key = [field_name.to_s, custom_field_class.name]

        @mutex.synchronize do
          return @cache[key] if @cache.key?(key)
        end

        found = custom_field_class.where(name: field_name.to_s).first

        @mutex.synchronize { @cache[key] = found }

        found
      end

      def clear_cache!
        @mutex.synchronize { @cache.clear }
      end

      def cache_size
        @mutex.synchronize { @cache.size }
      end

      private

      def blank?(value)
        value.nil? || value.to_s.strip.empty?
      end
    end
  end
end
