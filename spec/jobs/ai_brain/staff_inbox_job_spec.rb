require 'rails_helper'

describe AiBrain::StaffInboxJob do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:conversation) do
    AiBrain::StaffInbox.new(account).post(agent, 'Lembrete', SecureRandom.uuid)[1]
  end
  let(:message) do
    create(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :outgoing, sender: agent,
                     content: 'Quais meus pacientes amanhã?')
  end
  let(:client) { instance_double(AiBrain::Client) }

  before { allow(AiBrain::Client).to receive(:new).and_return(client) }

  it 'names the person by their login at the staff_inbox door and posts the reply and each follow-up as the bot' do
    allow(client).to receive(:post).and_return([200, { 'textToSend' => 'Você tem dois.', 'followUps' => ['https://api.test/connect/abc'] }])

    described_class.perform_now(message.id)

    expect(client).to have_received(:post).with('owner/messages', {
                                                  ownerUserId: agent.id, phoneNumber: "dashboard-user-#{agent.id}",
                                                  whatsAppMessageId: "chatwoot-#{message.id}", inboxId: nil, messageType: 'text',
                                                  text: 'Quais meus pacientes amanhã?', audio: nil, channel: 'staff_inbox'
                                                })
    replies = conversation.messages.where(sender: AiBrain::BotSender.for(account)).where('id > ?', message.id).order(:id)
    expect(replies.map(&:content)).to eq(['Você tem dois.', 'https://api.test/connect/abc'])
  end

  it 'sends a voice message as audio' do
    message.attachments.create!(account: account, file_type: :audio,
                                file: { io: StringIO.new('ogg'), filename: 'voz.ogg', content_type: 'audio/ogg' })
    message.update!(content: nil)
    allow(client).to receive(:post).and_return([200, { 'textToSend' => 'Entendi.' }])

    described_class.perform_now(message.id)

    expect(client).to have_received(:post).with('owner/messages', hash_including(
                                                                    channel: 'staff_inbox', messageType: 'audio', text: nil,
                                                                    audio: { data: Base64.strict_encode64('ogg'), contentType: 'audio/ogg' }
                                                                  ))
  end

  it 'handles only what the person the conversation belongs to writes there' do
    admin = create(:user, account: account, role: :administrator)
    whatsapp_staff = create(:conversation, account: account, additional_attributes: { 'ai_brain_audience' => 'staff' })
    others = [
      create(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :outgoing, sender: admin,
                       content: 'oi'),
      create(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :outgoing, sender: agent,
                       content: 'nota', private: true),
      conversation.messages.where(sender_type: 'AgentBot').first,
      create(:message, account: account, inbox: whatsapp_staff.inbox, conversation: whatsapp_staff, message_type: :outgoing, sender: agent,
                       content: 'oi')
    ]

    expect(described_class.handles?(message)).to be(true)
    expect(others.map { |other| described_class.handles?(other) }).to all(be(false))
  end

  it "uses the person's WhatsApp number as the turn key when they have the private channel" do
    admin = create(:user, account: account, role: :administrator)
    AiBrainOwner.create!(account: account, user: admin, phone_number: '+5511999990000')

    expect(AiBrainOwner.turn_key(account, admin)).to eq('+5511999990000')
    expect(AiBrainOwner.turn_key(account, agent)).to eq("dashboard-user-#{agent.id}")
  end
end
