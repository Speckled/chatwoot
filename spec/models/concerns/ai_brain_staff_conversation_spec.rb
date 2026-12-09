# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AiBrainStaffConversation do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:staff_contact) { create(:contact, account: account, additional_attributes: { 'ai_brain_staff_inbox_ids' => [inbox.id] }) }

  it 'flags the conversations a staff contact starts later in the inbox their messages came through' do
    conversation = create(:conversation, account: account, inbox: inbox, contact: staff_contact)
    elsewhere = create(:conversation, account: account, inbox: create(:inbox, account: account), contact: staff_contact)
    other = create(:conversation, account: account, inbox: inbox)

    expect(conversation).to be_ai_brain_staff
    expect(elsewhere).not_to be_ai_brain_staff
    expect(other).not_to be_ai_brain_staff
    expect(account.conversations.ai_brain_staff).to contain_exactly(conversation)
    expect(account.conversations.without_ai_brain_staff).to contain_exactly(elsewhere, other)
  end

  it 'never assigns a staff conversation to an agent' do
    agent = create(:user, account: account, auto_offline: false)
    create(:inbox_member, inbox: inbox, user: agent)
    allow(Redis::Alfred).to receive(:rpoplpush).and_return(agent.id)

    staff = create(:conversation, account: account, inbox: inbox, contact: staff_contact, assignee: nil)
    client = create(:conversation, account: account, inbox: inbox, assignee: nil)

    expect(staff.reload.assignee).to be_nil
    expect(client.reload.assignee).to eq(agent)
  end

  describe 'a conversation with the assistant in the internal staff inbox' do
    let(:agent) { create(:user, account: account, role: :agent) }
    let(:other_agent) { create(:user, account: account, role: :agent) }
    let(:admin) { create(:user, account: account, role: :administrator) }
    let(:staff_inbox) { create(:channel_api, account: account, webhook_url: nil, additional_attributes: { 'ai_brain_staff_inbox' => true }).inbox }
    let(:own_attributes) { { 'ai_brain_audience' => 'staff', 'ai_brain_staff_user_id' => agent.id } }
    let!(:own) { create(:conversation, account: account, inbox: staff_inbox, additional_attributes: own_attributes) }
    let!(:same_attributes_elsewhere) do
      create(:conversation, account: account, inbox: create(:channel_api, account: account).inbox, additional_attributes: own_attributes)
    end
    let!(:whatsapp_staff) { create(:conversation, account: account, inbox: inbox, contact: staff_contact) }

    it 'belongs to the person it names, and only in the internal staff inbox' do
      expect(own.ai_brain_staff_user_id).to eq(agent.id)
      expect(own).to be_ai_brain_own_staff_conversation(agent)
      expect(own).not_to be_ai_brain_own_staff_conversation(other_agent)
      expect(same_attributes_elsewhere.ai_brain_staff_user_id).to be_nil
      expect(whatsapp_staff.ai_brain_staff_user_id).to be_nil
      expect(account.conversations.ai_brain_own_staff(agent)).to contain_exactly(own)
      expect(account.conversations.ai_brain_own_staff(other_agent)).to be_empty
    end

    it 'is the only staff conversation the person sees' do
      patient = create(:conversation, account: account, inbox: inbox)

      expect(account.conversations.without_ai_brain_staff_except_own(agent)).to contain_exactly(own, patient)
      expect(account.conversations.without_ai_brain_staff_except_own(other_agent)).to contain_exactly(patient)
    end

    it 'is hidden from everyone but the person and the administrators' do
      expect(own.ai_brain_hidden_from?(agent)).to be(false)
      expect(own.ai_brain_hidden_from?(admin)).to be(false)
      expect(own.ai_brain_hidden_from?(other_agent)).to be(true)
      expect(own.ai_brain_visible_members).to contain_exactly(agent)
      expect(whatsapp_staff.ai_brain_hidden_from?(agent)).to be(true)
      expect(whatsapp_staff.ai_brain_visible_members).to be_empty
    end

    it 'is never auto-assigned, even if an administrator turns auto-assignment on' do
      staff_inbox.update!(enable_auto_assignment: true)
      online_agent = create(:user, account: account, auto_offline: false)
      create(:inbox_member, inbox: staff_inbox, user: online_agent)
      allow(Redis::Alfred).to receive(:rpoplpush).and_return(online_agent.id)

      conversation = create(:conversation, account: account, inbox: staff_inbox, assignee: nil,
                                           additional_attributes: { 'ai_brain_audience' => 'staff', 'ai_brain_staff_user_id' => agent.id })

      expect(conversation.reload.assignee).to be_nil
    end
  end
end
