# frozen_string_literal: true

# Integration test para TimeEntry con Redmine cargado.
#
# Ejecutar (desde el root de Redmine):
#   bundle exec rake redmine:plugins:test NAME=redmine_cf_inheritance RAILS_ENV=test
#
# Requiere los fixtures de core que se declaran abajo. Asume que:
#   - Existen los modelos IssueCustomField / TimeEntryCustomField / ProjectCustomField.
#   - El plugin está registrado y los patches ya se aplicaron vía after_initialize.
#
# No usamos el test_helper standalone del plugin acá; este test corre bajo el
# test_helper del core de Redmine (que carga DB, fixtures, etc.).

require File.expand_path('../../../../test/test_helper', __dir__)

class TimeEntryInheritanceTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :projects_trackers, :trackers, :issue_statuses,
           :issue_categories, :enumerations, :issues, :versions

  def setup
    @issue_cf, @te_cf, @project_cf = setup_custom_fields
    configurar_chain(%w[TimeEntry Issue Project])
  end

  def teardown
    CfInheritance::Config.reset_for_tests!
    CfInheritance::Resolver.clear_cache!
  end

  test 'TE hereda Perfil del Issue asociado' do
    issue = issues(:issues_001)
    set_cf_value(issue, @issue_cf, 'Arq')

    te = nuevo_time_entry(issue: issue)
    assert te.save, te.errors.full_messages.to_sentence

    assert_equal 'Arq', te.custom_field_value(@te_cf.id)
  end

  test 'TE respeta valor manual en Perfil' do
    issue = issues(:issues_001)
    set_cf_value(issue, @issue_cf, 'Arq')

    te = nuevo_time_entry(issue: issue, perfil_manual: 'Manual')
    assert te.save, te.errors.full_messages.to_sentence

    assert_equal 'Manual', te.custom_field_value(@te_cf.id)
  end

  test 'TE sin Issue (project-level) hereda Perfil del Project' do
    project = projects(:projects_001)
    set_cf_value(project, @project_cf, 'DesdeProyecto')

    te = nuevo_time_entry(issue: nil, project: project)
    assert te.save, te.errors.full_messages.to_sentence

    assert_equal 'DesdeProyecto', te.custom_field_value(@te_cf.id)
  end

  test 'TE con Issue sin Perfil cae al Project (fallback de la cadena)' do
    project = projects(:projects_001)
    issue = issues(:issues_001) # sin Perfil seteado
    set_cf_value(project, @project_cf, 'Fallback')

    te = nuevo_time_entry(issue: issue)
    assert te.save, te.errors.full_messages.to_sentence

    assert_equal 'Fallback', te.custom_field_value(@te_cf.id)
  end

  test 'overwrite=true pisa el valor manual' do
    issue = issues(:issues_001)
    set_cf_value(issue, @issue_cf, 'Arq')
    configurar_chain(%w[TimeEntry Issue Project], overwrite: true)

    te = nuevo_time_entry(issue: issue, perfil_manual: 'Manual')
    assert te.save, te.errors.full_messages.to_sentence

    assert_equal 'Arq', te.custom_field_value(@te_cf.id)
  end

  test 'fallo en el Inheritor no aborta el save del TimeEntry' do
    issue = issues(:issues_001)
    set_cf_value(issue, @issue_cf, 'Arq')

    # Forzamos un fallo en el flujo del walker hacia este issue (sin tocar el
    # resto). El TE igual se tiene que guardar con éxito; el valor puede
    # quedar sin copiar, pero el save no debe abortar.
    issue.singleton_class.define_method(:custom_field_value) { |_| raise 'boom' }

    te = nuevo_time_entry(issue: issue)
    assert te.save, "el save no debería abortar aunque el hook falle: #{te.errors.full_messages}"
  end

  private

  def setup_custom_fields
    issue_cf = IssueCustomField.find_or_create_by!(name: 'Perfil') do |cf|
      cf.field_format = 'string'
      cf.is_for_all   = true
    end
    issue_cf.update!(tracker_ids: Tracker.pluck(:id)) if issue_cf.tracker_ids.empty?

    te_cf = TimeEntryCustomField.find_or_create_by!(name: 'Perfil') do |cf|
      cf.field_format = 'string'
      cf.is_for_all   = true
    end

    project_cf = ProjectCustomField.find_or_create_by!(name: 'Perfil') do |cf|
      cf.field_format = 'string'
      cf.is_for_all   = true
    end

    CfInheritance::Resolver.clear_cache!
    [issue_cf, te_cf, project_cf]
  end

  def configurar_chain(klasses, overwrite: false)
    CfInheritance::Config.ui_source_override = {
      'chains' => [{
        'field_name' => 'Perfil',
        'chain'      => klasses,
        'overwrite'  => overwrite
      }]
    }
    CfInheritance::Config.reset_cache!
  end

  def set_cf_value(object, cf, value)
    object.custom_field_values = { cf.id => value }
    object.save!
  end

  def nuevo_time_entry(issue:, project: nil, perfil_manual: nil)
    project ||= (issue&.project || projects(:projects_001))
    te = TimeEntry.new(
      project:  project,
      issue:    issue,
      user:     User.find(2),
      activity: TimeEntryActivity.first || Enumeration.find_by(type: 'TimeEntryActivity'),
      hours:    1.0,
      spent_on: Date.today,
      comments: 'cf_inheritance integration test'
    )
    te.custom_field_values = { @te_cf.id => perfil_manual } if perfil_manual
    te
  end
end
