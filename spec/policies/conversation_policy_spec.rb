require 'rails_helper'

RSpec.describe ConversationPolicy, type: :policy do
  subject { described_class }

  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:administrator_context) { { user: administrator, account: account, account_user: administrator.account_users.find_by(account: account) } }
  let(:agent_context) { { user: agent, account: account, account_user: agent.account_users.find_by(account: account) } }

  let(:conversation) { create(:conversation, account: account) }

  permissions :destroy? do
    context 'when user is an administrator' do
      it 'allows destroy' do
        expect(subject).to permit(administrator_context, conversation)
      end
    end

    context 'when user is an agent' do
      it 'denies destroy' do
        expect(subject).not_to permit(agent_context, conversation)
      end
    end
  end

  permissions :index? do
    context 'when user is authenticated' do
      it 'allows index' do
        expect(subject).to permit(agent_context, conversation)
      end
    end
  end

  permissions :show? do
    context 'when user is an administrator' do
      it 'allows access' do
        expect(subject).to permit(administrator_context, conversation)
      end
    end

    context 'when agent has inbox access' do
      let(:inbox) { create(:inbox, account: account) }
      let(:conversation) { create(:conversation, account: account, inbox: inbox) }

      before { create(:inbox_member, user: agent, inbox: inbox) }

      it 'allows access' do
        expect(subject).to permit(agent_context, conversation)
      end
    end

    context 'when agent has team access' do
      let(:team) { create(:team, account: account) }
      let(:conversation) { create(:conversation, :with_team, account: account, team: team) }

      before { create(:team_member, team: team, user: agent) }

      it 'allows access' do
        expect(subject).to permit(agent_context, conversation)
      end
    end

    context 'when agent lacks inbox and team access' do
      let(:conversation) { create(:conversation, account: account) }

      it 'denies access' do
        expect(subject).not_to permit(agent_context, conversation)
      end
    end
  end

  permissions :show? do
    context 'with a conversation the AI Brain started to message staff' do
      let(:staff_conversation) { create(:conversation, account: account, additional_attributes: { 'ai_brain_audience' => 'staff' }) }

      before { create(:inbox_member, user: agent, inbox: staff_conversation.inbox) }

      it 'lets administrators open it and keeps agents out, even with inbox access' do
        expect(subject).to permit(administrator_context, staff_conversation)
        expect(subject).not_to permit(agent_context, staff_conversation)
      end
    end

    context 'with conversations with the assistant in the internal staff inbox' do
      let(:staff_inbox) { create(:channel_api, account: account, webhook_url: nil, additional_attributes: { 'ai_brain_staff_inbox' => true }).inbox }
      let(:other_agent) { create(:user, account: account, role: :agent) }
      let(:own) do
        create(:conversation, account: account, inbox: staff_inbox,
                              additional_attributes: { 'ai_brain_audience' => 'staff', 'ai_brain_staff_user_id' => agent.id })
      end
      let(:others) do
        create(:conversation, account: account, inbox: staff_inbox,
                              additional_attributes: { 'ai_brain_audience' => 'staff', 'ai_brain_staff_user_id' => other_agent.id })
      end

      before { create(:inbox_member, user: agent, inbox: staff_inbox) }

      it "lets an agent open their own and not someone else's, and administrators any" do
        expect(subject).to permit(agent_context, own)
        expect(subject).not_to permit(agent_context, others)
        expect(subject).to permit(administrator_context, own)
        expect(subject).to permit(administrator_context, others)
      end
    end
  end
end
