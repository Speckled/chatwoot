# Conversations the AI Brain starts to message staff, such as a reminder to a professional, through the clinic's own
# inboxes. Only account administrators see them, and the AI never answers them. A contact flagged as staff for an inbox
# (STAFF_INBOXES_KEY) makes every conversation created there afterwards staff-only as well. The AI Brain flags a staff
# member's contact in every AI Brain WhatsApp inbox as soon as they have a WhatsApp number, and takes the flag off when
# they stop being staff (Apps::StaffController); a message the bot sends to staff flags its inbox too. An inbox the AI
# Brain starts serving later is added to every flagged contact (AiBrainInbox). Existing conversations never change.
#
# The one exception is the internal staff inbox (AiBrain::StaffInbox). There each staff member with a login has one
# conversation with the assistant, which names them in STAFF_USER_KEY, and that person sees it too. Visibility follows the
# attribute, never the assignee, which anyone with access to the conversation can change.
module AiBrainStaffConversation
  extend ActiveSupport::Concern

  AUDIENCE_KEY = 'ai_brain_audience'.freeze
  STAFF_AUDIENCE = 'staff'.freeze
  STAFF_INBOXES_KEY = 'ai_brain_staff_inbox_ids'.freeze
  STAFF_USER_KEY = 'ai_brain_staff_user_id'.freeze
  # Marks the internal staff inbox's API channel.
  STAFF_INBOX_MARKER = 'ai_brain_staff_inbox'.freeze
  STAFF_INBOX_IDS_SQL = <<~SQL.squish.freeze
    SELECT inboxes.id FROM inboxes INNER JOIN channel_api ON channel_api.id = inboxes.channel_id
    WHERE inboxes.channel_type = 'Channel::Api' AND channel_api.additional_attributes @> '{"ai_brain_staff_inbox": true}'
  SQL
  OWN_STAFF_SQL = "conversations.additional_attributes->>'ai_brain_staff_user_id' = :user_id " \
                  "AND conversations.inbox_id IN (#{STAFF_INBOX_IDS_SQL})".freeze

  included do
    scope :ai_brain_staff, -> { where("conversations.additional_attributes->>'ai_brain_audience' = 'staff'") }
    scope :without_ai_brain_staff, -> { where("conversations.additional_attributes->>'ai_brain_audience' IS DISTINCT FROM 'staff'") }
    # The user's own conversation with the assistant in the internal staff inbox.
    scope :ai_brain_own_staff, ->(user) { ai_brain_staff.where(OWN_STAFF_SQL, user_id: user.id.to_s) }
    # What an agent may see: no staff conversation except their own with the assistant.
    scope :without_ai_brain_staff_except_own, lambda { |user|
      where("conversations.additional_attributes->>'ai_brain_audience' IS DISTINCT FROM 'staff' OR (#{OWN_STAFF_SQL})", user_id: user.id.to_s)
    }

    before_create :inherit_ai_brain_staff_audience
  end

  class_methods do
    def ai_brain_staff_contact?(contact, inbox_id)
      Array(contact&.additional_attributes&.dig(STAFF_INBOXES_KEY)).include?(inbox_id)
    end

    def ai_brain_staff_inbox?(inbox)
      inbox.channel_type == 'Channel::Api' && inbox.channel.additional_attributes&.dig(STAFF_INBOX_MARKER) == true
    end
  end

  def ai_brain_staff?
    additional_attributes&.dig(AUDIENCE_KEY) == STAFF_AUDIENCE
  end

  # The staff member whose conversation with the assistant this is, in the internal staff inbox; nil for any other
  # conversation.
  def ai_brain_staff_user_id
    return unless ai_brain_staff? && self.class.ai_brain_staff_inbox?(inbox)

    additional_attributes[STAFF_USER_KEY]&.to_i
  end

  def ai_brain_own_staff_conversation?(user)
    user.is_a?(User) && ai_brain_staff_user_id == user.id
  end

  # The inbox's agents who may see the conversation; administrators always may.
  def ai_brain_visible_members
    return inbox.members unless ai_brain_staff?

    User.where(id: ai_brain_staff_user_id)
  end

  def ai_brain_hidden_from?(user)
    ai_brain_staff? && !ai_brain_own_staff_conversation?(user) && !account.administrators.exists?(user.id)
  end

  # A patient's conversation in an AI Brain inbox, which has AI Brain sessions. Conversations the AI Brain started to message
  # staff never have one.
  def ai_brain_session?
    inbox.ai_brain_inbox.present? && !ai_brain_staff?
  end

  # Whether the AI may answer: never in a staff conversation, and otherwise while no person has taken it over.
  def ai_brain_bot_owned?
    !ai_brain_staff? && ai_brain_conversation&.state.in?([nil, 'bot'])
  end

  private

  def inherit_ai_brain_staff_audience
    return unless self.class.ai_brain_staff_contact?(contact, inbox_id)

    self.additional_attributes = (additional_attributes || {}).merge(AUDIENCE_KEY => STAFF_AUDIENCE)
  end
end
