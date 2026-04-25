# frozen_string_literal: true

require_relative '../cf_inheritance'
require_relative 'config'
require_relative 'source_walker'

module CfInheritance
  # Orquestador de la herencia: resuelve el valor (vía SourceWalker) y lo
  # asigna al CustomFieldValue del target, respetando `overwrite` y
  # `only_on_create`. Nunca re-raise: cualquier excepción se absorbe en ERROR.
  module Inheritor
    class << self
      # Aplica TODAS las chains de Config que matcheen con la clase del target.
      # Pensado para el hook `before_save`.
      def apply_all(target)
        Config.load.each do |chain|
          next unless chain.applies_to?(target)

          apply(target, chain)
        end
      end

      # rubocop:disable Metrics/MethodLength -- logs + guards son inherentes
      def apply(target, chain)
        return if skip_due_to_only_on_create?(target, chain)

        cfv = find_cfv(target, chain)
        return unless cfv

        if present?(cfv.value) && !chain.overwrite
          CfInheritance.logger.debug(
            "skip: #{class_and_id(target)} ya tiene valor en '#{chain.field_name}'"
          )
          return
        end

        value, source = SourceWalker.walk(target, chain)
        if blank?(value)
          CfInheritance.logger.debug(
            "sin valor para '#{chain.field_name}' en #{class_and_id(target)}"
          )
          return
        end

        cfv.value = value
        CfInheritance.logger.info(
          "copiado '#{chain.field_name}' " \
          "de #{class_and_id(source)} a #{class_and_id(target)}"
        )
      rescue StandardError => e
        CfInheritance.logger.error(
          "error aplicando chain '#{chain_field_name(chain)}' " \
          "a #{class_and_id(target)}: #{e.class} #{e.message}"
        )
        nil
      end
      # rubocop:enable Metrics/MethodLength

      private

      def skip_due_to_only_on_create?(target, chain)
        return false unless chain.only_on_create

        !target.respond_to?(:new_record?) || !target.new_record?
      end

      def find_cfv(target, chain)
        return nil unless target.respond_to?(:custom_field_values)

        cfvs = target.custom_field_values
        if chain.field_id
          cfvs.detect { |cfv| cfv.custom_field_id == chain.field_id }
        else
          cfvs.detect { |cfv| cf_name(cfv) == chain.field_name }
        end
      end

      def cf_name(cfv)
        return nil unless cfv.respond_to?(:custom_field)

        cf = cfv.custom_field
        cf.respond_to?(:name) ? cf.name : nil
      end

      def class_and_id(obj)
        return 'nil' if obj.nil?

        id = obj.respond_to?(:id) ? obj.id : '?'
        "#{obj.class.name}##{id}"
      end

      def chain_field_name(chain)
        return 'nil' unless chain

        chain.field_name
      end

      def present?(value)
        !value.nil? && !value.to_s.strip.empty?
      end

      def blank?(value)
        !present?(value)
      end
    end
  end
end
