# frozen_string_literal: true

# Integration test para la herencia entre Issues + fallback a Project.
#
# Ejecutar (desde el root de Redmine):
#   bundle exec rake redmine:plugins:test NAME=redmine_cf_inheritance RAILS_ENV=test

require File.expand_path('../../../../test/test_helper', __dir__)

class IssueInheritanceTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :enabled_modules, :projects_trackers, :trackers, :issue_statuses,
           :issue_categories, :enumerations, :issues, :versions

  def setup
    @issue_cf, @project_cf = setup_custom_fields
    configurar_chain(%w[Issue Issue Project])
  end

  def teardown
    CfInheritance::Config.reset_for_tests!
    CfInheritance::Resolver.clear_cache!
  end

  test 'Issue hijo hereda Perfil de su padre' do
    padre = crear_issue(perfil: 'Padre')
    hijo  = crear_issue(parent: padre, perfil: nil)

    assert_equal 'Padre', hijo.custom_field_value(@issue_cf.id)
  end

  test 'Issue sin padre hereda Perfil del Project' do
    project = projects(:projects_001)
    set_cf_value(project, @project_cf, 'DesdeProyecto')

    issue = crear_issue(perfil: nil, project: project)

    assert_equal 'DesdeProyecto', issue.custom_field_value(@issue_cf.id)
  end

  test 'cadena 3 niveles: abuelo con Perfil, padre y hijo sin él → hijo termina con el Perfil del abuelo' do
    # Nota: el hook también dispara en padre.save, así que padre termina con
    # el valor del abuelo propagado. Lo que importa es el end-state del hijo.
    abuelo = crear_issue(perfil: 'Abuelo')
    padre  = crear_issue(parent: abuelo, perfil: nil)
    hijo   = crear_issue(parent: padre,  perfil: nil)

    assert_equal 'Abuelo', hijo.custom_field_value(@issue_cf.id)
  end

  test 'Issue respeta su propio valor manual (overwrite=false)' do
    padre = crear_issue(perfil: 'Padre')
    hijo  = crear_issue(parent: padre, perfil: 'Manual')

    assert_equal 'Manual', hijo.custom_field_value(@issue_cf.id)
  end

  test 'overwrite=true pisa el valor manual del hijo con el del padre' do
    padre = crear_issue(perfil: 'Padre')
    configurar_chain(%w[Issue Issue Project], overwrite: true)

    hijo = crear_issue(parent: padre, perfil: 'Manual')

    assert_equal 'Padre', hijo.custom_field_value(@issue_cf.id)
  end

  private

  def setup_custom_fields
    issue_cf = IssueCustomField.find_or_create_by!(name: 'Perfil') do |cf|
      cf.field_format = 'string'
      cf.is_for_all   = true
    end
    issue_cf.update!(tracker_ids: Tracker.pluck(:id)) if issue_cf.tracker_ids.empty?

    project_cf = ProjectCustomField.find_or_create_by!(name: 'Perfil') do |cf|
      cf.field_format = 'string'
      cf.is_for_all   = true
    end

    CfInheritance::Resolver.clear_cache!
    [issue_cf, project_cf]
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

  def crear_issue(parent: nil, perfil: nil, project: nil)
    project ||= projects(:projects_001)
    issue = Issue.new(
      project:  project,
      tracker:  project.trackers.first || Tracker.first,
      author:   User.find(2),
      status:   IssueStatus.first,
      priority: IssuePriority.first || Enumeration.find_by(type: 'IssuePriority'),
      subject:  'cf_inheritance test issue'
    )
    issue.parent_issue_id = parent.id if parent
    issue.custom_field_values = { @issue_cf.id => perfil } if perfil
    issue.save!
    issue.reload
  end
end
