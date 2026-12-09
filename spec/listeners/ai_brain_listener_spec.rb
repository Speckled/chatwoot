# frozen_string_literal: true

require 'rails_helper'

describe AiBrainListener do
  let(:listener) { described_class.instance }
  let(:account) { create(:account) }
  let(:channel) do
    Channel::Whatsapp.create!(account: account, phone_number: '+5511999990000', provider: 'test', provider_config: { 'source' => 'ai_brain_test' })
  end
  let(:inbox) do
    inbox = create(:inbox, account: account, channel: channel)
    AiBrainInbox.create!(account: account, inbox: inbox, active: true)
    inbox
  end

  it 'hands a client reply to the AI and never a staff reply' do
    client = create(:conversation, account: account, inbox: inbox)
    staff = create(:conversation, account: account, inbox: inbox, additional_attributes: { 'ai_brain_audience' => 'staff' })
    client_reply = create(:message, account: account, inbox: inbox, conversation: client, message_type: :incoming, content: 'Ok!')
    staff_reply = create(:message, account: account, inbox: inbox, conversation: staff, message_type: :incoming, content: 'Ok!')
    allow(AiBrain::ResponseJob).to receive(:perform_later)

    listener.message_created(Events::Base.new(:'message.created', Time.zone.now, message: client_reply))
    listener.message_created(Events::Base.new(:'message.created', Time.zone.now, message: staff_reply))

    expect(AiBrain::ResponseJob).to have_received(:perform_later).with(client_reply.id).once
    expect(AiBrain::ResponseJob).not_to have_received(:perform_later).with(staff_reply.id)
  end

  it 'clears the inactivity prompt when either side writes, and not for a private note' do
    conversation = create(:conversation, account: account, inbox: inbox, status: :open)
    state = AiBrainConversation.create!(account: account, conversation: conversation, state: 'human')
    state.show_inactivity_prompt!('close_required')
    note = create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, private: true, content: 'nota')
    reply = create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, content: 'Olá!')

    listener.message_created(Events::Base.new(:'message.created', Time.zone.now, message: note))
    expect(state.reload.inactivity_prompt).to eq('close_required')

    listener.message_created(Events::Base.new(:'message.created', Time.zone.now, message: reply))
    expect(state.reload).to have_attributes(inactivity_prompt: nil, inactivity_prompted_at: nil)
  end

  context 'with a Cloud API inbox, where each sender has their own thread' do
    let(:channel) do
      create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', sync_templates: false, validate_provider_config: false)
    end

    it 'hands a staff member’s message in their staff conversation to the staff agent, and never one from former staff' do
      staff_contact = create(:contact, account: account, phone_number: '+5551999990002',
                                       additional_attributes: { 'ai_brain_staff_inbox_ids' => [inbox.id] })
      former_contact = create(:contact, account: account, phone_number: '+5551999990003')
      staff_thread = create(:contact_inbox, contact: staff_contact, inbox: inbox, source_id: '5551999990002')
      staff = create(:conversation, account: account, inbox: inbox, contact: staff_contact, contact_inbox: staff_thread)
      former = create(:conversation, account: account, inbox: inbox, contact: former_contact,
                                     additional_attributes: { 'ai_brain_audience' => 'staff' })
      staff_message = create(:message, account: account, inbox: inbox, conversation: staff, message_type: :incoming, content: 'oi')
      former_message = create(:message, account: account, inbox: inbox, conversation: former, message_type: :incoming, content: 'oi')
      note = create(:message, account: account, inbox: inbox, conversation: staff, message_type: :outgoing, private: true, content: 'nota')
      allow(AiBrain::StaffConversationJob).to receive(:perform_later)
      allow(AiBrain::ResponseJob).to receive(:perform_later)

      [staff_message, former_message, note].each do |message|
        listener.message_created(Events::Base.new(:'message.created', Time.zone.now, message: message))
      end

      expect(staff.reload.ai_brain_staff?).to be(true)
      expect(AiBrain::StaffConversationJob).to have_received(:perform_later).with(staff_message.id).once
      expect(AiBrain::StaffConversationJob).to have_received(:perform_later).once
      expect(AiBrain::ResponseJob).not_to have_received(:perform_later)
    end

    it 'does not hand a staff member’s message to the staff agent while the AI Brain is off in the inbox' do
      staff_contact = create(:contact, account: account, phone_number: '+5551999990002',
                                       additional_attributes: { 'ai_brain_staff_inbox_ids' => [inbox.id] })
      staff_thread = create(:contact_inbox, contact: staff_contact, inbox: inbox, source_id: '5551999990002')
      staff = create(:conversation, account: account, inbox: inbox, contact: staff_contact, contact_inbox: staff_thread)
      inbox.ai_brain_inbox.update!(active: false)
      staff_message = create(:message, account: account, inbox: inbox, conversation: staff, message_type: :incoming, content: 'oi')
      allow(AiBrain::StaffConversationJob).to receive(:perform_later)

      listener.message_created(Events::Base.new(:'message.created', Time.zone.now, message: staff_message.reload))

      expect(AiBrain::StaffConversationJob).not_to have_received(:perform_later)
    end
  end

  it 'hands what a staff member writes in their conversation of the internal staff inbox to the staff agent, and nothing else there' do
    agent = create(:user, account: account, role: :agent)
    own = AiBrain::StaffInbox.new(account).post(agent, 'Lembrete', SecureRandom.uuid)[1]
    written = create(:message, account: account, inbox: own.inbox, conversation: own, message_type: :outgoing, sender: agent, content: 'oi')
    by_admin = create(:message, account: account, inbox: own.inbox, conversation: own, message_type: :outgoing,
                                sender: create(:user, account: account, role: :administrator), content: 'oi')
    allow(AiBrain::StaffInboxJob).to receive(:perform_later)
    allow(AiBrain::StaffConversationJob).to receive(:perform_later)
    allow(AiBrain::ResponseJob).to receive(:perform_later)

    [written, by_admin, own.messages.first].each do |message|
      listener.message_created(Events::Base.new(:'message.created', Time.zone.now, message: message))
    end

    expect(AiBrain::StaffInboxJob).to have_received(:perform_later).with(written.id).once
    expect(AiBrain::StaffInboxJob).to have_received(:perform_later).once
    expect(AiBrain::StaffConversationJob).not_to have_received(:perform_later)
    expect(AiBrain::ResponseJob).not_to have_received(:perform_later)
  end

  it 'leaves the AI session alone when an administrator opens or resolves a staff conversation' do
    staff = create(:conversation, account: account, inbox: inbox, additional_attributes: { 'ai_brain_audience' => 'staff' })
    staff.open!
    allow(AiBrain::SessionHandoffJob).to receive(:perform_later)
    allow(AiBrain::SessionEndJob).to receive(:perform_later)

    listener.conversation_opened(Events::Base.new(:'conversation.opened', Time.zone.now, conversation: staff))
    listener.conversation_resolved(Events::Base.new(:'conversation.resolved', Time.zone.now, conversation: staff))

    expect(AiBrain::SessionHandoffJob).not_to have_received(:perform_later)
    expect(AiBrain::SessionEndJob).not_to have_received(:perform_later)
    expect(staff.reload.ai_brain_conversation).to be_nil
  end
end
