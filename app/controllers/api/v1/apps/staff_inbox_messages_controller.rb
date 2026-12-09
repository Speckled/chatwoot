# Posts the assistant's message to a staff member with a login in their conversation of the internal staff inbox
# (AiBrain::StaffInbox): a reminder, or the notice of a patient's question. No WhatsApp window applies there and no
# template is used. A retry with the same outgoingId returns the message already posted instead of posting again.
class Api::V1::Apps::StaffInboxMessagesController < Api::V1::Apps::BaseController
  before_action :fetch_account
  before_action :fetch_user

  def create
    if params[:outgoingId].blank? || params[:text].blank?
      return render json: { error: 'outgoingId and text are required' }, status: :unprocessable_entity
    end

    message, conversation, duplicate = AiBrain::StaffInbox.new(@account).post(@user, params[:text].to_s, params[:outgoingId].to_s)
    render json: { chatwootMessageId: message.id, chatwootConversationId: conversation.id,
                   chatwootConversationDisplayId: conversation.display_id, contactId: conversation.contact_id, duplicate: duplicate }
  end

  private

  def fetch_account
    @account = Account.find_by(id: params[:account_id])
    render json: { error: 'Account not found' }, status: :not_found unless @account
  end

  def fetch_user
    @user = @account.users.find_by(id: params[:userId])
    render json: { error: 'The user is not in the account' }, status: :unprocessable_entity unless @user
  end
end
