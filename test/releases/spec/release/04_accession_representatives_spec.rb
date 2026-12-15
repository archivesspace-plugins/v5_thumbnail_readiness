require_relative '../release_helper'

# Scenarios of the ANW-3070 specification tested here:
#   9   Identify representative digital object instances on accessions
#   10  Remediate duplicative representative digital object instances on accessions
#   11  Remediate duplicative representative digital object instances on accessions failure
RSpec.describe 'Accessions with more than one representative instance (scenarios 9 to 11)' do
  data = {}
  before(:all) { data[:rows], = report('accession_representatives') }

  context 'Scenario 9: an administrator runs the report' do
    it 'lists Two reps, with its two representative instances and its other one' do
      expect(by_record(data[:rows]).keys).to eq(['Two reps'])
      expect(data[:rows].map { |r| r['current_representative'] }).to eq(['Y', 'Y', ''])
    end
  end

  context 'Scenario 11: the archivist marks both representative instances to keep and uploads the file' do
    it 'rejects the accession with an error and leaves both representative' do
      two = data[:rows].map(&:dup)
      two[0]['make_representative'] = two[1]['make_representative'] = 'Y'
      result, = remediate(two, dry_run: false)
      expect(reps('Two reps')).to eq(['Y', 'Y', ''])
      expect(result.map { |r| [r['result'], r['message'].include?('more than one Y')] }.uniq).to eq([['error', true]])
    end
  end

  context 'Scenario 10: the archivist marks the second instance to keep and uploads the file' do
    it 'keeps only that instance representative' do
      edit = data[:rows].map(&:dup)
      edit[1]['make_representative'] = 'Y'
      remediate(edit, dry_run: false)
      expect(reps('Two reps')).to eq(['', 'Y', ''])
    end

    it 'leaves no accession in the report run again' do
      expect(report('accession_representatives')[0]).to be_empty
    end
  end
end
