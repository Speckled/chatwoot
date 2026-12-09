require 'rails_helper'

RSpec.describe Conversations::PermissionFilterService do
  let(:account) { create(:account) }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let!(:another_conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let!(:inbox) { create(:inbox, account: account) }

  # This inbox_member is used to establish the agent's access to the inbox
  before { create(:inbox_member, user: agent, inbox: inbox) }

  describe '#perform' do
    context 'when user is an administrator' do
      it 'returns all conversations' do
        result = described_class.new(
          account.conversations,
          admin,
          account
        ).perform

        expect(result).to include(conversation)
        expect(result).to include(another_conversation)
        expect(result.count).to eq(2)
      end
    end

    context 'when user is an agent' do
      it 'returns all conversations with no further filtering' do
        inbox_ids = agent.inboxes.where(account_id: account.id).pluck(:id)

        # The base implementation returns all conversations
        # expecting the caller to filter by assigned inboxes
        result = described_class.new(
          account.conversations.where(inbox_id: inbox_ids),
          agent,
          account
        ).perform

        expect(result).to include(conversation)
        expect(result).to include(another_conversation)
        expect(result.count).to eq(2)
      end
    end

    context 'when plan_hint_selective_filter is enabled' do
      let!(:other_inbox) { create(:inbox, account: account) }
      let!(:inaccessible_conversation) { create(:conversation, account: account, inbox: other_inbox) }

      it 'returns the same conversations as the default scoping for an agent' do
        default_result = described_class.new(account.conversations, agent, account).perform
        hinted_result = described_class.new(account.conversations, agent, account, plan_hint_selective_filter: true).perform

        expect(hinted_result.to_a).to match_array(default_result.to_a)
        expect(hinted_result).not_to include(inaccessible_conversation)
      end

      it 'keeps the planner hint in the generated query' do
        hinted_result = described_class.new(account.conversations, agent, account, plan_hint_selective_filter: true).perform

        expect(hinted_result.to_sql).to include('conversations.inbox_id + 0')
      end

      it 'does not change administrator scoping' do
        result = described_class.new(account.conversations, admin, account, plan_hint_selective_filter: true).perform

        expect(result.to_sql).not_to include('inbox_id + 0')
        expect(result).to include(inaccessible_conversation)
      end
    end

    context 'with a conversation the AI Brain started to message staff' do
      let!(:staff_conversation) { create(:conversation, account: account, inbox: inbox, additional_attributes: { 'ai_brain_audience' => 'staff' }) }

      it 'shows it to administrators only' do
        expect(described_class.new(account.conversations, admin, account).perform).to include(staff_conversation)

        [false, true].each do |hint|
          result = described_class.new(account.conversations, agent, account, plan_hint_selective_filter: hint).perform
          expect(result).to include(conversation)
          expect(result).not_to include(staff_conversation)
        end
      end

      context 'with conversations with the assistant in the internal staff inbox' do
        let(:staff_inbox) do
          create(:channel_api, account: account, webhook_url: nil, additional_attributes: { 'ai_brain_staff_inbox' => true }).inbox
        end
        let(:other_agent) { create(:user, account: account, role: :agent) }
        let!(:own) do
          create(:conversation, account: account, inbox: staff_inbox,
                                additional_attributes: { 'ai_brain_audience' => 'staff', 'ai_brain_staff_user_id' => agent.id })
        end
        let!(:others) do
          create(:conversation, account: account, inbox: staff_inbox,
                                additional_attributes: { 'ai_brain_audience' => 'staff', 'ai_brain_staff_user_id' => other_agent.id })
        end

        before do
          create(:inbox_member, user: agent, inbox: staff_inbox)
          create(:inbox_member, user: other_agent, inbox: staff_inbox)
        end

        it "shows an agent their own and nobody else's, and administrators all of them" do
          [false, true].each do |hint|
            result = described_class.new(account.conversations, agent, account, plan_hint_selective_filter: hint).perform
            expect(result).to include(conversation, own)
            expect(result).not_to include(others, staff_conversation)
          end
          expect(described_class.new(account.conversations, admin, account).perform).to include(own, others, staff_conversation)
        end
      end
    end
  end
end
