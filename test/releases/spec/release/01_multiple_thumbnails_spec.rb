require_relative '../release_helper'

# Scenarios of the ANW-3070 specification tested here:
#   1   Identify resources and archival objects fitting pre-Make Representative conditions to show
#       multiple thumbnails or icons from digital object instances
#   2   Successfully designate one digital object instance of impacted records as representative
#   3   Unsuccessfully designate one digital object instance of impacted records as representative
RSpec.describe 'Records showing several thumbnails or icons (scenarios 1 to 3)' do
  data = {}
  statuses = ->(rows) { by_record(rows).map { |title, list| [title, list.map { |r| r['result'] }.uniq.join] }.to_h }

  context 'Scenario 1: an administrator runs the report for one repository' do
    before(:all) { data[:rows], data[:log], data[:header] = report('multiple_thumbnails') }

    it 'marks make_representative as the column to edit' do
      expect(data[:header].grep(/editable/)).to eq(['make_representative (editable)'])
    end

    it 'lists each record with its case' do
      cases = by_record(data[:rows]).map { |title, list| [title, list.map { |r| r['case'] }.uniq.join] }.to_h
      expect(cases).to eq('Multi A' => 'no_representative', 'Multi B' => 'no_representative', 'C1 data' => 'representative_not_shown',
                          'C3 link' => 'representative_not_shown', 'C4 unpublished' => 'representative_not_shown')
    end

    it 'explains each case in the log, with the README link' do
      expect(data[:log]).to include('no_representative: 2 records. No representative instance',
                                    'representative_not_shown: 3 records. The representative instance',
                                    'v5_thumbnail_readiness#records-showing-several-thumbnails-or-icons')
    end
  end

  context 'when the archivist marks one instance on Multi A, C1 data and C3 link, two on Multi B, ' \
          'and C3 link is edited after the report' do
    before(:all) do
      edit = data[:rows].map(&:dup)
      choose = ->(title, n) { edit.select { |r| TITLE[r['record_uri']] == title }[n]['make_representative'] = 'Y' }
      choose.('Multi A', 1)
      choose.('C1 data', 1)
      choose.('C3 link', 1)
      choose.('Multi B', 0)
      choose.('Multi B', 1)
      call(:Post, U['C3 link'], call(:Get, U['C3 link']).merge('title' => 'C3 link edited'))
      data[:edit] = edit
    end

    context 'and uploads the file as a dry run' do
      before(:all) { data[:dry], = remediate(data[:edit], dry_run: true) }

      context 'Scenario 2: the records with one mark' do
        it 'would change Multi A and C1 data, skip the edited C3 link, and leave C4 unpublished' do
          expect(statuses.(data[:dry]).values_at('Multi A', 'C1 data', 'C3 link', 'C4 unpublished'))
            .to eq(['would change', 'would change', 'skipped', 'unchanged'])
        end

        it 'are not written' do
          expect([reps('Multi A'), reps('C1 data')]).to eq([['', ''], ['Y', '']])
        end

        it 'say which representative instance a move replaces' do
          message = data[:dry].find { |r| TITLE[r['record_uri']] == 'C1 data' }['message']
          expect(message).to include('instead of')
          expect(message.scan('#1').length).to eq(2)
        end
      end

      context 'Scenario 3: the record with two marks' do
        it 'is an error' do
          expect(statuses.(data[:dry])['Multi B']).to eq('error')
        end
      end
    end

    context 'and uploads the file for real' do
      before(:all) { data[:real], _, data[:real_header] = remediate(data[:edit], dry_run: false) }

      it 'writes a result CSV with the same editable mark, then the result and message' do
        expect(data[:real_header].last(3)).to eq(['make_representative (editable)', 'result', 'message'])
      end

      context 'Scenario 2: the records with one mark' do
        it 'make the marked instance of Multi A representative' do
          expect(reps('Multi A')).to eq(['', 'Y'])
        end

        it 'move the representative flag of C1 data to the marked instance' do
          expect(reps('C1 data')).to eq(['', 'Y'])
        end
      end

      context 'Scenario 3: the record with two marks' do
        it 'is left unchanged, with an error on its rows' do
          expect(reps('Multi B')).to eq(['', ''])
          rows = data[:real].select { |r| TITLE[r['record_uri']] == 'Multi B' }
          expect(rows.map { |r| [r['result'], r['message'].include?('more than one Y')] }.uniq).to eq([['error', true]])
        end
      end

      context 'the record edited after the report' do
        it 'is skipped because its lock version changed' do
          expect(reps('C3 link')).to eq(['Y', ''])
          expect(data[:real]).to include(a_hash_including('result' => 'skipped', 'message' => a_string_including('lock version')))
        end
      end
    end

    context 'Scenario 2: when the archivist runs the report again' do
      before(:all) { data[:again], = report('multiple_thumbnails') }

      it 'leaves out the records fixed by the upload' do
        expect(by_record(data[:again]).keys & ['Multi A', 'C1 data']).to be_empty
      end

      it "applies a file that keeps only the marked row, without the current representative's row" do
        only_y = data[:again].select { |r| TITLE[r['record_uri']] == 'C4 unpublished' }.last.merge('make_representative' => 'Y')
        result, = remediate([only_y], dry_run: false)
        expect(reps('C4 unpublished')).to eq(['', 'Y'])
        expect(result.first['message']).to include('instead of')
      end
    end
  end
end
