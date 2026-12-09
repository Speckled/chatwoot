# The account's internal staff inbox: an API inbox, with no WhatsApp behind it, where each staff member with a login has
# one conversation with the assistant. The inbox is made the first time the assistant writes to someone there and found
# again by the mark on its channel (AiBrainStaffConversation::STAFF_INBOX_MARKER), never by its name, which an
# administrator may change. It is not an AI Brain inbox: the patient agent and the AI Brain's inbox lists never see it.
#
# The conversation belongs to the user it names in ai_brain_staff_user_id, whatever its status, and carries the staff
# audience, so only that person and the administrators see it. Its contact is one of its own, found by the identifier
# ai-brain-staff-user-{user id}, with no phone number and no e-mail: the login is the person's identity, and the contact only
# carries the conversation. Each message keeps the conversation open and assigned to the person, so Chatwoot notifies them
# (the bell, e-mail, the mobile app) as it does for any conversation assigned to them.
class AiBrain::StaffInbox
  def initialize(account)
    @account = account
  end

  # Posts the text as the assistant's bot in the user's conversation. A message with an outgoing id already posted there is
  # returned instead, with duplicate true. Returns [message, conversation, duplicate].
  def post(user, text, outgoing_id)
    conversation = conversation_for(user)
    conversation.with_lock do
      sent = conversation.messages.find_by("additional_attributes->>'ai_brain_outgoing_id' = ?", outgoing_id)
      next [sent, conversation, true] if sent

      keep_with!(conversation, user)
      [conversation.messages.create!(account: @account, inbox: conversation.inbox, message_type: :outgoing, content: text,
                                     sender: AiBrain::BotSender.for(@account),
                                     additional_attributes: { 'ai_brain_outgoing_id' => outgoing_id }), conversation, false]
    end
  end

  def inbox
    @inbox ||= find_inbox || create_inbox
  end

  private

  def find_inbox
    @account.inboxes.where(channel_type: 'Channel::Api').where("inboxes.id IN (#{AiBrainStaffConversation::STAFF_INBOX_IDS_SQL})")
            .order(:id).first
  end

  # Named after the bot, so the bot is asked for before the account lock: its first call may ask the backend for the name.
  def create_inbox
    name = I18n.with_locale(@account.locale) { I18n.t('ai_brain.staff_inbox.name', assistant: AiBrain::BotSender.for(@account).name) }
    @account.with_lock do
      find_inbox || begin
        channel = @account.api_channels.create!(additional_attributes: { AiBrainStaffConversation::STAFF_INBOX_MARKER => true })
        @account.inboxes.create!(name: name, channel: channel, enable_auto_assignment: false)
      end
    end
  end

  def conversation_for(user)
    inbox.inbox_members.find_or_create_by!(user: user)
    find_conversation(user) || @account.with_lock { find_conversation(user) || create_conversation(user) }
  end

  # Staff audience and internal inbox both required, as every check of a person's own conversation: a conversation of the
  # inbox that only names the person is not theirs.
  def find_conversation(user)
    inbox.conversations.ai_brain_own_staff(user).order(:id).first
  end

  def create_conversation(user)
    contact = staff_contact(user)
    contact_inbox = inbox.contact_inboxes.find_by(contact: contact) || ContactInboxBuilder.new(contact: contact, inbox: inbox).perform
    # Reloaded because a new conversation copies its trigger-set display id in a way that leaves it marked as changed, and a
    # changed record cannot be locked.
    @account.conversations.create!(inbox: inbox, contact: contact, contact_inbox: contact_inbox, assignee: user,
                                   additional_attributes: { AiBrainStaffConversation::AUDIENCE_KEY => AiBrainStaffConversation::STAFF_AUDIENCE,
                                                            AiBrainStaffConversation::STAFF_USER_KEY => user.id }).reload
  end

  # Flagged as staff for this inbox, like a staff member's WhatsApp contact for the WhatsApp inboxes.
  def staff_contact(user)
    contact = @account.contacts.find_or_create_by!(identifier: "ai-brain-staff-user-#{user.id}") { |created| created.name = user.name }
    attributes = contact.additional_attributes || {}
    flagged = Array(attributes[AiBrainStaffConversation::STAFF_INBOXES_KEY])
    unless flagged.include?(inbox.id)
      contact.update!(additional_attributes: attributes.merge(AiBrainStaffConversation::STAFF_INBOXES_KEY => flagged | [inbox.id]))
    end
    contact
  end

  # Reopened when it was resolved or snoozed, and handed back to the person when anyone else holds it.
  def keep_with!(conversation, user)
    conversation.update!(status: :open) unless conversation.open?
    conversation.update!(assignee: user) unless conversation.assignee_id == user.id
  end
end
