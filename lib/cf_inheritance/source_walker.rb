# frozen_string_literal: true

require_relative '../cf_inheritance'
require_relative 'resolver'

module CfInheritance
  # Recorre las fuentes definidas en una Chain contra un target concreto y
  # devuelve el primer valor no-blank + el objeto fuente del que vino.
  #
  #   SourceWalker.walk(time_entry, chain) # => ['Arq', #<Issue 42>] o [nil, nil]
  #
  # La resolución target→objeto_fuente sigue la tabla del spec:
  #   TimeEntry → Issue    : target.issue
  #   TimeEntry → Project  : target.project
  #   Issue     → Issue    : target.parent, recursivo (límite MAX_ANCESTOR_DEPTH)
  #   Issue     → Project  : target.project
  module SourceWalker
    class << self
      def walk(target, chain)
        return [nil, nil] if target.nil? || chain.nil?

        chain.source_classes.each do |source_class|
          value, src = probe(target, source_class, chain)
          return [value, src] if present?(value)
        end

        [nil, nil]
      end

      private

      def probe(target, source_class, chain)
        case [target.class.name, source_class]
        when %w[TimeEntry Issue]   then probe_single(target.issue,   chain)
        when %w[TimeEntry Project] then probe_single(target.project, chain)
        when %w[Issue Issue]       then probe_ancestors(target, chain)
        when %w[Issue Project]     then probe_single(target.project, chain)
        else
          [nil, nil]
        end
      end

      def probe_single(obj, chain)
        return [nil, nil] unless obj

        read_cf_from(obj, chain)
      end

      def probe_ancestors(issue, chain)
        current = issue.parent
        depth = 0

        while current && depth < CfInheritance::MAX_ANCESTOR_DEPTH
          value, src = read_cf_from(current, chain)
          return [value, src] if present?(value)

          current = current.parent
          depth += 1
        end

        # Si salimos del loop porque pegamos al tope y TODAVÍA hay ancestros
        # arriba, lo dejamos explícito en el log. Sirve para detectar jerarquías
        # patológicamente profundas sin romper el save.
        if current && depth >= CfInheritance::MAX_ANCESTOR_DEPTH
          CfInheritance.logger.warn(
            "límite de ancestros (#{CfInheritance::MAX_ANCESTOR_DEPTH}) " \
            "alcanzado desde Issue##{issue_id_safe(issue)}"
          )
        end

        [nil, nil]
      end

      def read_cf_from(obj, chain)
        cf = find_custom_field(obj, chain)
        return [nil, nil] unless cf

        value = obj.custom_field_value(cf.id)
        present?(value) ? [value, obj] : [nil, nil]
      end

      def find_custom_field(obj, chain)
        # chain.field_id es un override SÓLO del CFV target (lo usa Inheritor).
        # Para las fuentes siempre resolvemos por nombre: cada subclase de
        # CustomField (IssueCustomField / TimeEntryCustomField / ...) tiene su
        # propio espacio de IDs, así que un mismo field_id no puede apuntar al
        # CF target y al CF fuente al mismo tiempo. El spec garantiza que el
        # field_name es idéntico en toda la chain, y eso es lo que usamos acá.
        cf_class = custom_field_class_for(obj)
        return nil unless cf_class

        Resolver.lookup(chain.field_name, cf_class)
      end

      def custom_field_class_for(obj)
        case obj.class.name
        when 'Issue'     then defined?(IssueCustomField)     ? IssueCustomField     : nil
        when 'TimeEntry' then defined?(TimeEntryCustomField) ? TimeEntryCustomField : nil
        when 'Project'   then defined?(ProjectCustomField)   ? ProjectCustomField   : nil
        end
      end

      def present?(value)
        !value.nil? && !value.to_s.strip.empty?
      end

      def issue_id_safe(issue)
        issue.respond_to?(:id) ? issue.id : '?'
      end
    end
  end
end
