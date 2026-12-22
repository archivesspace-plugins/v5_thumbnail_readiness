require_relative '../release_helper'

# Scenarios of the ANW-3070 specification tested here:
#   4   Identify resources which will show a different AO thumbnail/icon post-migration without
#       remediation
#   5   Identify resources which will show a resource thumbnail/icon instead of an AO thumbnail/icon
#       post-migration without remediation
RSpec.describe 'Resources whose thumbnail changes in v5 (scenarios 4 and 5)' do
  data = {}
  before(:all) { data[:rows], data[:log] = report('resource_cover') }

  context 'when an administrator runs the report' do
    it 'lists Cover A, Cover B and Cover Earlier, and no other resource' do
      expect(by_record(data[:rows]).keys.sort).to eq(['Cover A', 'Cover B', 'Cover Earlier'])
    end

    it 'explains each case in the log' do
      expect(data[:log]).to include('upgrade_marks_competing: 2 records.', 'own_representative_not_shown: 1 record.')
    end

    context 'Scenario 4: a resource whose v5 thumbnail comes from an archival object that only the upgrade makes representative' do
      it 'lists Cover Earlier as upgrade_marks_competing' do
        expect(by_record(data[:rows])['Cover Earlier'].first['case']).to eq('upgrade_marks_competing')
      end
    end

    context "Scenario 5: a resource whose v5 thumbnail is its own instead of an archival object's" do
      it 'lists Cover A, whose only instance the upgrade marks, as upgrade_marks_competing' do
        expect(by_record(data[:rows])['Cover A'].first.values_at('case', 'competing_record_uri', 'would_185_remark'))
          .to eq(['upgrade_marks_competing', U['Cover A'], ''])
      end

      it 'lists Cover B, whose own representative instance 4.2.1 cannot show, as own_representative_not_shown' do
        expect(by_record(data[:rows])['Cover B'].first.values_at('case', 'competing_record_uri', 'would_185_remark'))
          .to eq(['own_representative_not_shown', U['Cover B'], ''])
      end
    end
  end

  context 'when the archivist uploads that report to Apply Changes' do
    it 'fails, since there is nothing to apply, and the log says where to read why' do
      status, log, = run_job('v5_thumbnail_readiness_remediate_job', {'dry_run' => true}, csv: csv_of(data[:rows]))
      expect(status).to eq('failed')
      expect(log).to include('nothing to apply', '#resources-whose-thumbnail-may-change')
    end
  end
end
