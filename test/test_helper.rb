# frozen_string_literal: true

# Test helper para unit tests standalone (no levanta Redmine).
#
# Estrategia:
#   - Agregar lib/ al LOAD_PATH.
#   - Stubear un Rails.logger mínimo si no existe.
#   - Stubear Setting.plugin_redmine_cf_inheritance como getter mutable.
#   - Stubear IssueCustomField / TimeEntryCustomField / ProjectCustomField con
#     un registry en memoria compatible con `.where(name: X).first`.
#
# Los integration tests de fase 3 no usarán este helper — usarán el de Redmine.

$LOAD_PATH.unshift File.expand_path('../lib', __dir__)

require 'minitest/autorun'
require 'logger'
require 'stringio'

# ---- Rails stub ----------------------------------------------------------------

unless defined?(Rails)
  module Rails
    class << self
      def logger
        @logger ||= Logger.new(StringIO.new)
      end

      attr_writer :logger
    end
  end
end

# ---- Setting stub --------------------------------------------------------------
# Redmine expone Setting.plugin_<nombre> vía method_missing. Acá usamos un
# accessor plano: los tests pueden hacer `Setting.plugin_redmine_cf_inheritance = {...}`
# y leer con el mismo método.

unless defined?(Setting)
  class Setting
    class << self
      attr_accessor :plugin_redmine_cf_inheritance
    end
  end
end

# ---- CustomField subclasses stubs ---------------------------------------------
# Compatibles con `.where(name: X).first` (lo que usa Resolver).

module FakeCustomFieldRegistry
  module ClassMethods
    def records
      @records ||= {}
    end

    def register(name, cf)
      records[name.to_s] = cf
    end

    def reset!
      @records = {}
    end

    def where(conditions)
      Relation.new(records[conditions[:name].to_s])
    end
  end

  def self.included(base)
    base.extend(ClassMethods)
  end

  class Relation
    def initialize(record)
      @record = record
    end

    def first
      @record
    end
  end
end

unless defined?(IssueCustomField)
  class IssueCustomField
    include FakeCustomFieldRegistry
  end
end

unless defined?(TimeEntryCustomField)
  class TimeEntryCustomField
    include FakeCustomFieldRegistry
  end
end

unless defined?(ProjectCustomField)
  class ProjectCustomField
    include FakeCustomFieldRegistry
  end
end

# ---- Plugin code ---------------------------------------------------------------

require 'cf_inheritance'
require 'cf_inheritance/chain'
require 'cf_inheritance/resolver'
require 'cf_inheritance/config'
require 'cf_inheritance/source_walker'
require 'cf_inheritance/inheritor'
