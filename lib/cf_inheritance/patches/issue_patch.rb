# frozen_string_literal: true

require_relative '../../cf_inheritance'
require_relative '../inheritor'

module CfInheritance
  module Patches
    # Patch que se `prepend`-ea a Issue. Mismo mecanismo que TimeEntryPatch:
    # before_save dispara la herencia, el Inheritor rescue-a cualquier fallo.
    module IssuePatch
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
