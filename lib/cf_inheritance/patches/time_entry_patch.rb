# frozen_string_literal: true

require_relative '../../cf_inheritance'
require_relative '../inheritor'

module CfInheritance
  module Patches
    # Patch que se `prepend`-ea a TimeEntry. Agrega un before_save que dispara
    # la herencia de custom fields configurada en Config.
    #
    # No valida nada: cualquier error del Inheritor queda rescuado adentro y
    # nunca aborta el save del time entry.
    module TimeEntryPatch
      def self.prepended(base)
        base.before_save :cf_inheritance_apply
      end

      private

      def cf_inheritance_apply
        CfInheritance::Inheritor.apply_all(self)
      end
    end
  end
end
