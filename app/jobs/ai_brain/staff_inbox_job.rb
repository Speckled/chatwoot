# Runs one turn of the staff agent for a message a staff member typed in their own conversation with the assistant in the
# internal staff inbox (AiBrain::StaffInbox), and posts the reply in that conversation as the AI Brain bot. They write
# from the reply box, so the message is outgoing and its sender is their login. The backend is told that login, the
# authenticated sender, and never the conversation's attribute, its contact or the text, which anyone could edit or write.
# Retries, the apology and follow-ups are StaffConversationJob's.
class AiBrain::StaffInboxJob < AiBrain::StaffConversationJob
  # A text or voice message, not a private note, that the person the conversation belongs to wrote in it. An
  # administrator reading someone else's conversation, and the bot's own messages, start no turn.
  def self.handles?(message)
    message.outgoing? && !message.private? && message.sender.is_a?(User) &&
      message.conversation.ai_brain_own_staff_conversation?(message.sender) &&
      (message.content.present? || audio_of(message).present?)
  end

  private

  def body
    super.merge(ownerUserId: @message.sender_id, phoneNumber: AiBrainOwner.turn_key(@message.account, @message.sender), inboxId: nil,
                channel: 'staff_inbox')
  end
end
