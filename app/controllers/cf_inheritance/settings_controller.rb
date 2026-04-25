# frozen_string_literal: true

module CfInheritance
  # Controller auxiliar: sólo expone el endpoint "Reset a YAML".
  # La edición normal de las chains pasa por SettingsController#plugin del core
  # de Redmine (POST a /admin/plugins/redmine_cf_inheritance).
  class SettingsController < ApplicationController
    before_action :require_admin

    def reset
      Setting.plugin_redmine_cf_inheritance = { 'chains_yaml' => '' }
      CfInheritance::Config.reset_cache!
      CfInheritance::Resolver.clear_cache!

      flash[:notice] = l('cf_inheritance.settings.reset_notice')
      redirect_to plugin_settings_path(id: 'redmine_cf_inheritance')
    end
  end
end
