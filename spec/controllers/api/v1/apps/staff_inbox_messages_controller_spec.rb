# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'AI Brain internal staff inbox API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, name: 'Carla') }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:path) { "/api/v1/apps/chatwoot-main/accounts/#{account.id}/staff_inbox/messages" }
  let(:headers) { { 'X-Api-Key' => 'test-key' } }

  around { |example| with_modified_env(AI_BRAIN_API_KEY: 'test-key') { example.run } }

  def post_message(user: agent, outgoing_id: SecureRandom.uuid, text: 'Lembrete: reunião às 14h')
    post path, headers: headers, params: { userId: user.id, text: text, outgoingId: outgoing_id }, as: :json
    response.parsed_body
  end

  it 'creates the internal staff inbox the first time, an API inbox with auto-assignment off, the person a member of it' do
    allow(AiBrain::BotSender).to receive(:assistant_name).and_return('Clara')

    inbox = Conversation.find(post_message['chatwootConversationId']).inbox

    expect(response).to have_http_status(:ok)
    expect(inbox).to have_attributes(channel_type: 'Channel::Api', enable_auto_assignment: false, name: 'Clara · Team')
    expect(inbox.channel).to have_attributes(webhook_url: nil, additional_attributes: { 'ai_brain_staff_inbox' => true })
    expect(inbox.ai_brain_inbox).to be_nil
    expect(inbox.members).to contain_exactly(agent)
  end

  it 'starts the person’s conversation with the assistant: open, staff audience, assigned to them, with a staff contact of its own' do
    body = post_message
    conversation = Conversation.find(body['chatwootConversationId'])

    expect(conversation).to have_attributes(status: 'open', assignee: agent, display_id: body['chatwootConversationDisplayId'])
    expect(conversation).to be_ai_brain_own_staff_conversation(agent)
    expect(conversation.contact).to have_attributes(id: body['contactId'], identifier: "ai-brain-staff-user-#{agent.id}", name: 'Carla',
                                                    phone_number: nil, email: nil)
    expect(Conversation.ai_brain_staff_contact?(conversation.contact, conversation.inbox_id)).to be(true)
  end

  it 'posts the text as the assistant’s bot' do
    body = post_message

    expect(Message.find(body['chatwootMessageId'])).to have_attributes(message_type: 'outgoing', content: 'Lembrete: reunião às 14h',
                                                                       sender: AiBrain::BotSender.for(account))
    expect(body['duplicate']).to be(false)
  end

  it 'does not take a conversation of the inbox that names the person without the staff audience as theirs' do
    inbox = Conversation.find(post_message(user: other_agent)['chatwootConversationId']).inbox
    forged = create(:conversation, account: account, inbox: inbox, additional_attributes: { 'ai_brain_staff_user_id' => agent.id })

    conversation = Conversation.find(post_message['chatwootConversationId'])

    expect(conversation).not_to eq(forged)
    expect(conversation).to be_ai_brain_own_staff_conversation(agent)
    expect(forged.messages).to be_empty
  end

  it 'uses the same inbox for everyone in the account, and one conversation per person' do
    first = post_message
    second = post_message
    others = post_message(user: other_agent)

    expect(second['chatwootConversationId']).to eq(first['chatwootConversationId'])
    expect(others['chatwootConversationId']).not_to eq(first['chatwootConversationId'])
    expect(Conversation.find(others['chatwootConversationId']).inbox_id).to eq(Conversation.find(first['chatwootConversationId']).inbox_id)
    expect(account.inboxes.where(channel_type: 'Channel::Api').count).to eq(1)
  end

  it 'finds the inbox another request made while it waited for the account lock' do
    inbox = AiBrain::StaffInbox.new(account).inbox

    expect { expect(AiBrain::StaffInbox.new(account).send(:create_inbox)).to eq(inbox) }.not_to change(Inbox, :count)
  end

  it 'reopens a resolved conversation and hands it back to the person when someone else holds it' do
    conversation = Conversation.find(post_message['chatwootConversationId'])
    conversation.update!(status: :resolved, assignee: other_agent)

    expect(post_message['chatwootConversationId']).to eq(conversation.id)
    expect(conversation.reload).to have_attributes(status: 'open', assignee: agent)

    conversation.update!(assignee: nil)
    post_message
    expect(conversation.reload.assignee).to eq(agent)
  end

  it 'posts a message once for an outgoing id sent again' do
    first = post_message(outgoing_id: 'delivery-1')

    expect { post_message(outgoing_id: 'delivery-1') }.not_to change(Message, :count)
    expect(response.parsed_body).to include('chatwootMessageId' => first['chatwootMessageId'], 'duplicate' => true)
  end

  it 'notifies the person of the assistant’s message, and no other agent' do
    message = Message.find(post_message['chatwootMessageId'])
    create(:inbox_member, inbox: message.inbox, user: other_agent)

    Messages::NewMessageNotificationService.new(message: message).perform

    expect(agent.notifications.where(notification_type: 'assigned_conversation_new_message').count).to eq(1)
    expect(other_agent.notifications.count).to eq(0)
  end

  it 'refuses a user who is not in the account, an unknown account and a request without text' do
    post_message(user: create(:user))
    expect(response).to have_http_status(:unprocessable_entity)

    post '/api/v1/apps/chatwoot-main/accounts/0/staff_inbox/messages', headers: headers, params: { userId: agent.id, text: 'x', outgoingId: 'y' },
                                                                       as: :json
    expect(response).to have_http_status(:not_found)

    post_message(text: '')
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'requires the API key' do
    post path, params: { userId: agent.id, text: 'x', outgoingId: 'y' }, as: :json

    expect(response).to have_http_status(:unauthorized)
  end
end
